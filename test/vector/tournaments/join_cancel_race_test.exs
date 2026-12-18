defmodule Vector.Tournaments.JoinCancelRaceTest do
  @moduledoc """
  Join and cancel must agree on the state of a tournament.

  The bug these cover: both read the tournament row *before* their transaction
  and acted on that stale copy. A cancel committing just after a join refunded
  both entry fees while the game ran on — and the winner was still paid the
  prize, so the pot was paid out twice. The mirror case (a join landing just
  after a cancel) took a fee for a tournament that would never be played.

  Each test reproduces the race deterministically by handing the context the
  struct a racing request would have been holding.
  """
  use Vector.DataCase, async: false

  import Vector.Fixtures

  alias Vector.Payments.Transaction
  alias Vector.Tournaments
  alias Vector.Tournaments.TournamentParticipant

  defp seated_pending_tournament do
    creator = user_fixture(%{balance: Decimal.new("500")})
    tournament = tournament_fixture(creator, %{entry_fee: Decimal.new("100")})
    participant_fixture(tournament, creator, 1)
    %{creator: creator, tournament: tournament}
  end

  defp participants(tournament_id) do
    TournamentParticipant
    |> where(tournament_id: ^tournament_id)
    |> Repo.all()
  end

  defp entry_fee_statuses(tournament_id) do
    Transaction
    |> where(tournament_id: ^tournament_id, type: "entry_fee")
    |> Repo.all()
    |> Enum.map(& &1.status)
  end

  describe "join_tournament/2 against a stale tournament" do
    test "refuses a tournament that was cancelled after the caller read it" do
      %{tournament: tournament} = seated_pending_tournament()
      joiner = user_fixture(%{balance: Decimal.new("500")})

      # The cancel lands first; the joiner is still holding the pending copy.
      {:ok, _} = Tournaments.cancel_tournament(tournament)

      assert {:error, :tournament_not_open} = Tournaments.join_tournament(tournament, joiner)

      assert Decimal.equal?(balance(joiner), Decimal.new("500")),
             "joiner was charged for a cancelled tournament"

      assert length(participants(tournament.id)) == 1
    end

    test "refuses a tournament that filled up after the caller read it" do
      %{tournament: tournament} = seated_pending_tournament()
      first = user_fixture(%{balance: Decimal.new("500")})
      second = user_fixture(%{balance: Decimal.new("500")})

      participant_fixture(tournament, first, 2)

      assert {:error, :tournament_full} = Tournaments.join_tournament(tournament, second)

      assert Decimal.equal?(balance(second), Decimal.new("500"))
      assert length(participants(tournament.id)) == 2
    end

    test "refuses a tournament that already started" do
      %{tournament: tournament} = seated_pending_tournament()
      joiner = user_fixture(%{balance: Decimal.new("500")})

      {1, _} =
        Tournaments.Tournament
        |> where(id: ^tournament.id)
        |> Repo.update_all(set: [status: "active"])

      assert {:error, :tournament_not_open} = Tournaments.join_tournament(tournament, joiner)
      assert Decimal.equal?(balance(joiner), Decimal.new("500"))
    end

    test "refuses a second join by the same player" do
      %{creator: creator, tournament: tournament} = seated_pending_tournament()

      assert {:error, :already_joined} = Tournaments.join_tournament(tournament, creator)
      assert length(participants(tournament.id)) == 1
    end

    test "refuses a player who cannot cover the entry fee" do
      %{tournament: tournament} = seated_pending_tournament()
      broke = user_fixture(%{balance: Decimal.new("10")})

      assert {:error, :insufficient_balance} = Tournaments.join_tournament(tournament, broke)
      assert Decimal.equal?(balance(broke), Decimal.new("10"))
      assert length(participants(tournament.id)) == 1
    end
  end

  describe "cancel_tournament/1 against a stale tournament" do
    test "refuses to refund a tournament that started after the caller read it" do
      %{creator: creator, tournament: tournament} = seated_pending_tournament()
      joiner = user_fixture(%{balance: Decimal.new("500")})
      participant_fixture(tournament, joiner, 2)

      # The join won the race: the tournament is live and the game is on.
      {1, _} =
        Tournaments.Tournament
        |> where(id: ^tournament.id)
        |> Repo.update_all(set: [status: "active"])

      # The creator's cancel request is still holding the pending copy.
      assert {:error, :tournament_not_open} = Tournaments.cancel_tournament(tournament)

      assert reload(tournament).status == "active"

      assert Decimal.equal?(balance(creator), Decimal.new("500")),
             "entry fee was refunded while the game was still running"

      assert Decimal.equal?(balance(joiner), Decimal.new("500"))
      assert entry_fee_statuses(tournament.id) == ["success", "success"]
    end

    test "refuses to cancel a tournament twice" do
      %{creator: creator, tournament: tournament} = seated_pending_tournament()

      assert {:ok, _} = Tournaments.cancel_tournament(tournament)
      assert Decimal.equal?(balance(creator), Decimal.new("600"))

      assert {:error, :tournament_not_open} = Tournaments.cancel_tournament(tournament)

      assert Decimal.equal?(balance(creator), Decimal.new("600")),
             "entry fee was refunded twice"

      assert entry_fee_statuses(tournament.id) == ["refunded"]
    end
  end

  describe "seat allocation" do
    test "the database rejects two players on the same seat" do
      %{tournament: tournament} = seated_pending_tournament()
      other = user_fixture()

      assert_raise Ecto.ConstraintError, fn ->
        Repo.insert!(%TournamentParticipant{
          tournament_id: tournament.id,
          user_id: other.id,
          seat: 1,
          terms_accepted: true,
          terms_accepted_at: DateTime.utc_now() |> DateTime.truncate(:second),
          terms_version: "1.0"
        })
      end
    end
  end

  describe "the happy path still works" do
    test "a valid join seats the player, takes the fee and starts the game" do
      %{tournament: tournament} = seated_pending_tournament()
      joiner = user_fixture(%{balance: Decimal.new("500")})

      assert {:ok, {joined, updated_user}} = Tournaments.join_tournament(tournament, joiner)

      on_exit(fn ->
        for session <- Vector.Games.list_sessions_for_tournament(joined.id) do
          Vector.Games.GameSupervisor.stop_game(session.id)
        end
      end)

      assert Decimal.equal?(updated_user.balance, Decimal.new("400"))
      assert length(participants(tournament.id)) == 2
      assert Enum.sort(Enum.map(participants(tournament.id), & &1.seat)) == [1, 2]

      started = reload(tournament)
      assert started.status == "active"

      assert [session] = Vector.Games.list_sessions_for_tournament(tournament.id)
      assert session.status == "active"
    end
  end
end
