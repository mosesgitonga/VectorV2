defmodule Vector.Fixtures do
  @moduledoc """
  Minimal builders for the money paths.

  These insert structs directly rather than going through the context
  functions, so a test can set up any state — including states the public API
  would refuse to create — without triggering emails, payments or side effects.
  """

  alias Vector.Games.GameSession
  alias Vector.Payments.Transaction
  alias Vector.Repo
  alias Vector.Accounts.User
  alias Vector.Tournaments.{Tournament, TournamentParticipant}

  def user_fixture(attrs \\ %{}) do
    n = System.unique_integer([:positive])

    %User{
      email: "player#{n}@example.com",
      name: "Player #{n}",
      password_hash: "not-a-real-hash",
      email_confirmed: true,
      is_active: true,
      balance: Decimal.new("0")
    }
    |> struct!(normalize(attrs))
    |> Repo.insert!()
  end

  def tournament_fixture(creator, attrs \\ %{}) do
    n = System.unique_integer([:positive])

    %Tournament{
      creator_id: creator.id,
      name: "Tournament #{n}",
      game_type: "chess",
      entry_fee: Decimal.new("100"),
      prize_pool: Decimal.new("200"),
      status: "pending",
      max_players: 2,
      invite_code: "INV#{n}",
      platform_cut_percent: Decimal.new("0.15")
    }
    |> struct!(normalize(attrs))
    |> Repo.insert!()
  end

  @doc "Seats a player and records the matching paid entry-fee transaction."
  def participant_fixture(tournament, user, seat) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    participant =
      %TournamentParticipant{
        tournament_id: tournament.id,
        user_id: user.id,
        seat: seat,
        paid_at: now,
        terms_accepted: true,
        terms_accepted_at: now,
        terms_version: "1.0"
      }
      |> Repo.insert!()

    %Transaction{
      user_id: user.id,
      tournament_id: tournament.id,
      type: "entry_fee",
      amount: tournament.entry_fee,
      status: "success",
      paystack_reference: "VEC-TEST-#{System.unique_integer([:positive])}"
    }
    |> Repo.insert!()

    participant
  end

  def session_fixture(tournament, player_one, player_two, attrs \\ %{}) do
    %GameSession{
      tournament_id: tournament.id,
      player_one_id: player_one.id,
      player_two_id: player_two.id,
      game_type: tournament.game_type,
      status: "active",
      state: %{"current_turn" => "white"},
      move_history: [],
      current_turn: "white",
      started_at: DateTime.utc_now() |> DateTime.truncate(:second)
    }
    |> struct!(normalize(attrs))
    |> Repo.insert!()
  end

  @doc "A tournament that is under way: two seated players and a live session."
  def active_match_fixture(opts \\ []) do
    entry_fee = Keyword.get(opts, :entry_fee, Decimal.new("100"))
    balance = Keyword.get(opts, :balance, Decimal.new("0"))

    white = user_fixture(%{balance: balance})
    black = user_fixture(%{balance: balance})

    tournament =
      tournament_fixture(white, %{
        entry_fee: entry_fee,
        prize_pool: Decimal.mult(entry_fee, 2),
        status: "active"
      })

    participant_fixture(tournament, white, 1)
    participant_fixture(tournament, black, 2)
    session = session_fixture(tournament, white, black)

    %{tournament: tournament, white: white, black: black, session: session}
  end

  def balance(%User{id: id}), do: balance(id)
  def balance(user_id), do: Repo.get!(User, user_id).balance

  def reload(%module{id: id}), do: Repo.get!(module, id)

  defp normalize(attrs) when is_map(attrs), do: attrs
  defp normalize(attrs) when is_list(attrs), do: Map.new(attrs)
end
