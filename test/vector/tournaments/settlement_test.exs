defmodule Vector.Tournaments.SettlementTest do
  @moduledoc """
  A finished tournament must settle exactly once.

  The bug these cover: `resign` did not check whether the game was already
  over, and settlement unconditionally marked the tournament finished and paid
  the prize. The loser could therefore resign again after the result was in and
  credit the winner a second prize — repeatedly, because a finished game's
  GameServer stays alive — minting money out of a single entry pot.
  """
  # async: false — settlement spawns unlinked Tasks (ELO, email) that need the
  # shared sandbox connection.
  use Vector.DataCase, async: false

  import Vector.Fixtures

  alias Vector.Games
  alias Vector.Games.GameServer
  alias Vector.Tournaments

  # entry 100 each, pool 200, 15% cut => 170 to the winner.
  @prize Decimal.new("170.00")

  describe "on_game_finished/1" do
    test "pays the prize once, no matter how often it is called" do
      %{tournament: tournament, white: white, black: black, session: session} =
        active_match_fixture()

      finished = %{session | winner_id: white.id, result: "white_wins"}

      assert {:ok, _} = Tournaments.on_game_finished(finished)
      assert Decimal.equal?(balance(white), @prize)

      # Replays: a stale timer, a resign after the result, a duplicated frame.
      assert {:error, :already_settled} = Tournaments.on_game_finished(finished)
      assert {:error, :already_settled} = Tournaments.on_game_finished(finished)

      assert Decimal.equal?(balance(white), @prize), "winner was paid more than once"
      assert Decimal.equal?(balance(black), Decimal.new("0"))
      assert reload(tournament).status == "finished"
    end

    test "cannot be flipped to the other player after it has settled" do
      %{white: white, black: black, session: session} = active_match_fixture()

      assert {:ok, _} = Tournaments.on_game_finished(%{session | winner_id: white.id})

      # The loser re-settling with themselves as winner must change nothing.
      assert {:error, :already_settled} =
               Tournaments.on_game_finished(%{session | winner_id: black.id})

      assert Decimal.equal?(balance(white), @prize)
      assert Decimal.equal?(balance(black), Decimal.new("0"))
    end

    test "refunds a draw once" do
      %{tournament: tournament, white: white, black: black, session: session} =
        active_match_fixture()

      drawn = %{session | winner_id: nil, result: "draw"}

      assert {:ok, _} = Tournaments.on_game_finished(drawn)
      assert {:error, :already_settled} = Tournaments.on_game_finished(drawn)

      # 90% of a 100 entry fee, once each.
      assert Decimal.equal?(balance(white), Decimal.new("90.00"))
      assert Decimal.equal?(balance(black), Decimal.new("90.00"))
      assert reload(tournament).status == "finished"
    end
  end

  describe "finish_game/4" do
    test "only the first caller transitions the session" do
      %{white: white, black: black, session: session} = active_match_fixture()

      assert {:ok, finished} = Games.finish_game(session.id, white.id, "white_wins", "resign")
      assert finished.status == "finished"
      assert finished.result_reason == "resign"

      assert {:error, :already_finished} =
               Games.finish_game(session.id, black.id, "black_wins", "resign")

      reloaded = reload(session)
      assert reloaded.winner_id == white.id
      assert reloaded.result == "white_wins"
      assert Decimal.equal?(balance(white), @prize)
      assert Decimal.equal?(balance(black), Decimal.new("0"))
    end

    test "an abandon cannot overwrite a settled session" do
      %{white: white, session: session} = active_match_fixture()

      assert {:ok, _} = Games.finish_game(session.id, white.id, "white_wins", "checkmate")
      assert {:error, :already_finished} = Games.abandon_game(session.id)

      assert reload(session).status == "finished"
    end
  end

  describe "GameServer resign" do
    setup do
      match = active_match_fixture()
      start_supervised!({GameServer, match.session.id})
      match
    end

    test "a second resign is rejected and pays nothing", %{white: white, black: black, session: session} do
      assert {:ok, %{winner_id: winner_id, reason: "resign"}} =
               GameServer.resign(session.id, black.id)

      assert winner_id == white.id
      assert Decimal.equal?(balance(white), @prize)

      # The exploit: resign again, and again, after the game is over.
      assert {:error, :game_already_over} = GameServer.resign(session.id, black.id)
      assert {:error, :game_already_over} = GameServer.resign(session.id, black.id)

      assert Decimal.equal?(balance(white), @prize), "prize was paid more than once"
    end

    test "the winner cannot resign afterwards to pay the loser", %{white: white, black: black, session: session} do
      assert {:ok, _} = GameServer.resign(session.id, black.id)

      assert {:error, :game_already_over} = GameServer.resign(session.id, white.id)

      assert Decimal.equal?(balance(black), Decimal.new("0"))
      assert Decimal.equal?(balance(white), @prize)
    end

    test "moves are rejected once the game is over", %{black: black, session: session} do
      assert {:ok, _} = GameServer.resign(session.id, black.id)

      assert {:error, :game_already_over} =
               GameServer.make_move(session.id, black.id, %{"from" => [5, 2], "to" => [5, 4]})
    end

    test "a non-player cannot resign someone else's game", %{session: session} do
      stranger = user_fixture()

      assert {:error, :not_a_player} = GameServer.resign(session.id, stranger.id)
      assert reload(session).status == "active"
    end
  end

  describe "GameServer start" do
    test "refuses to run for a session that is already finished" do
      %{white: white, session: session} = active_match_fixture()

      assert {:ok, _} = Games.finish_game(session.id, white.id, "white_wins", "resign")

      # Rejoining a settled game's channel must not reopen it.
      assert {:error, :session_not_active} =
               Vector.Games.GameSupervisor.start_game(session.id)

      assert Decimal.equal?(balance(white), @prize)
    end
  end
end
