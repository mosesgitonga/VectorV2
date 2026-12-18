defmodule VectorWeb.GameChannel do
  use Phoenix.Channel

  alias Vector.Games
  alias Vector.Games.GameServer

  @impl true
  def join("game:" <> session_id, _params, socket) do
    user = socket.assigns.current_user

    case Games.get_session(session_id) do
      nil ->
        {:error, %{reason: "session_not_found"}}

      session ->
        if player_in_session?(session, user.id) do
          send(self(), {:after_join, session_id})
          {:ok, %{session_id: session_id}, assign(socket, :session_id, session_id)}
        else
          {:error, %{reason: "not_authorized"}}
        end
    end
  end

  @impl true
  def handle_info({:after_join, session_id}, socket) do
    user_id = socket.assigns.current_user.id

    # Receive timer-driven events (timeout/disconnect/abandon/afk/turn-pass)
    # the GameServer publishes — they arrive on this topic via PubSub and are
    # relayed to the client by the {event, payload} handle_info clauses below.
    Phoenix.PubSub.subscribe(Vector.PubSub, "game_events:#{session_id}")

    case Games.get_session(session_id) do
      nil ->
        :ok

      %{status: "active"} = session ->
        # Ensure the GameServer is running — it may not be if the node restarted.
        Vector.Games.GameSupervisor.start_game(session_id)
        GameServer.player_connected(session_id, user_id)

        case safe_call(fn -> GameServer.get_state(session_id) end) do
          {:ok, state} ->
            push(socket, "game_state", %{
              state: state.game_state,
              timing: state.timing,
              move_history: state.session.move_history || []
            })

          {:error, _} ->
            push_stored_state(socket, session)
        end

      session ->
        # Finished or abandoned: replay what was stored. Starting a server here
        # would reopen a settled game, letting its result be played out twice.
        push_stored_state(socket, session)
    end

    {:noreply, socket}
  end

  # Relay GameServer PubSub events (broadcast to "game_events:<id>") to the client.
  @impl true
  def handle_info({"game_over", payload}, socket) do
    push(socket, "game_over", payload)
    {:noreply, socket}
  end

  @impl true
  def handle_info({"turn_passed", payload}, socket) do
    push(socket, "turn_passed", payload)
    {:noreply, socket}
  end

  @impl true
  def handle_in("make_move", %{"move" => move}, socket) do
    session_id = socket.assigns.session_id
    user_id = socket.assigns.current_user.id

    case safe_call(fn -> GameServer.make_move(session_id, user_id, move) end) do
      {:ok, result} ->
        broadcast!(socket, "move_made", %{
          move: move,
          state: result.state,
          game_over: result.game_over,
          result: Map.get(result, :result),
          reason: Map.get(result, :reason),
          winner_id: Map.get(result, :winner_id),
          timing: Map.get(result, :timing)
        })

        {:reply, {:ok, result}, socket}

      {:error, reason} ->
        {:reply, {:error, %{reason: to_string(reason)}}, socket}
    end
  end

  @impl true
  def handle_in("resign", _params, socket) do
    session_id = socket.assigns.session_id
    user_id = socket.assigns.current_user.id

    case safe_call(fn -> GameServer.resign(session_id, user_id) end) do
      {:ok, result} ->
        broadcast!(socket, "game_over", result)
        {:reply, {:ok, result}, socket}

      {:error, reason} ->
        {:reply, {:error, %{reason: to_string(reason)}}, socket}
    end
  end

  @impl true
  def handle_in("ping", _params, socket) do
    {:reply, {:ok, %{pong: true}}, socket}
  end

  @impl true
  def terminate(_reason, socket) do
    session_id = socket.assigns[:session_id]
    user_id = socket.assigns.current_user.id

    if session_id do
      GameServer.player_disconnected(session_id, user_id)
    end

    :ok
  end

  # ── Private ────────────────────────────────────────────────────────────────

  # A GameServer is legitimately absent for a finished, abandoned or
  # idle-stopped game. A bare GenServer.call would exit and take the socket
  # down with it, so the client would see a reconnect loop instead of an error.
  defp safe_call(fun) do
    fun.()
  catch
    :exit, _ -> {:error, :game_unavailable}
  end

  defp push_stored_state(socket, session) do
    push(socket, "game_state", %{
      state: session.state,
      timing: nil,
      move_history: session.move_history || [],
      status: session.status,
      result: session.result,
      result_reason: session.result_reason,
      winner_id: session.winner_id
    })
  end

  defp player_in_session?(session, user_id) do
    session.player_one_id == user_id or session.player_two_id == user_id
  end
end
