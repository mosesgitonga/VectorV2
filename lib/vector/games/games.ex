defmodule Vector.Games do
  import Ecto.Query
  alias Vector.Repo
  alias Vector.Games.{GameSession, GameSupervisor}
  alias Vector.Games.Chess.Board, as: ChessBoard
  alias Vector.Games.Morris.Board, as: MorrisBoard

  def get_session(id), do: Repo.get(GameSession, id)

  def active_session_for(user_id) do
    GameSession
    |> where([gs], (gs.player_one_id == ^user_id or gs.player_two_id == ^user_id) and gs.status == "active")
    |> limit(1)
    |> Repo.one()
  end

  def get_session!(id), do: Repo.get!(GameSession, id)

  def list_sessions_for_tournament(tournament_id) do
    GameSession
    |> where(tournament_id: ^tournament_id)
    |> preload([:player_one, :player_two, :winner])
    |> Repo.all()
  end

  def create_session(attrs) do
    %GameSession{}
    |> GameSession.create_changeset(attrs)
    |> Repo.insert()
  end

  def start_game(session_id) do
    session = get_session!(session_id)
    initial_state = initial_state_for(session.game_type)

    with {:ok, session} <-
           session
           |> GameSession.start_changeset(initial_state)
           |> Repo.update(),
         {:ok, _pid} <- GameSupervisor.start_game(session_id) do
      {:ok, session}
    end
  end

  def record_move(session_id, new_state, move, next_turn) do
    session = get_session!(session_id)
    move_record = Map.merge(move, %{"at" => DateTime.utc_now() |> DateTime.to_iso8601()})

    session
    |> GameSession.move_changeset(new_state, move_record, next_turn)
    |> Repo.update()
  end

  @doc """
  Finish an active session and settle its tournament.

  The status transition is a conditional UPDATE (`"active"` → `"finished"`), so
  only the first caller ever wins the race. Any later attempt to finish the same
  session — a resign submitted after the game is over, a stale timer in a
  restarted GameServer, a replayed websocket frame — returns
  `{:error, :already_finished}` and never settles (or pays out) a second time.
  """
  def finish_game(session_id, winner_id, result, reason \\ nil) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    {count, rows} =
      GameSession
      |> where([gs], gs.id == ^session_id and gs.status == "active")
      |> select([gs], gs)
      |> Repo.update_all(
        set: [
          status: "finished",
          winner_id: winner_id,
          result: result,
          result_reason: reason,
          current_turn: nil,
          finished_at: now,
          updated_at: now
        ]
      )

    case {count, rows} do
      {1, [session]} ->
        Vector.Tournaments.on_game_finished(session)
        {:ok, session}

      {0, _} ->
        {:error, :already_finished}
    end
  end

  @doc """
  Abandon an active session (both players vanished before a result).

  Conditional on `status = "active"` for the same reason as `finish_game/4`: a
  session that already finished must keep its result and its payout.
  """
  def abandon_game(session_id) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    {count, _} =
      GameSession
      |> where([gs], gs.id == ^session_id and gs.status == "active")
      |> Repo.update_all(set: [status: "abandoned", finished_at: now, updated_at: now])

    if count == 1, do: :ok, else: {:error, :already_finished}
  end

  defp initial_state_for("chess"), do: ChessBoard.initial_state()
  defp initial_state_for("morris"), do: MorrisBoard.initial_state()
end
