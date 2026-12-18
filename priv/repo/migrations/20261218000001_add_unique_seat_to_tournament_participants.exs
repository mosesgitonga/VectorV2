defmodule Vector.Repo.Migrations.AddUniqueSeatToTournamentParticipants do
  use Ecto.Migration

  def change do
    # Two joins racing for the last seat used to produce two participants
    # holding seat 2 — the seat number came from a count taken outside any
    # lock — which left the tournament permanently unstartable. The join path
    # now serialises on the tournament row; this index is the database's own
    # guarantee that a seat can only ever be taken once.
    create unique_index(:tournament_participants, [:tournament_id, :seat])
  end
end
