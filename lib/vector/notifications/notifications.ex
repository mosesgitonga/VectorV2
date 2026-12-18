defmodule Vector.Notifications do
  alias Vector.Notifications.Emails
  alias Vector.Mailer

  def send_confirmation_email(user, token) do
    user
    |> Emails.confirmation_email(token)
    |> Mailer.deliver()
  end

  def send_password_reset_email(user, token) do
    user
    |> Emails.password_reset_email(token)
    |> Mailer.deliver()
  end

  def send_tournament_invite(invitee_email, tournament) do
    invite_url = "#{app_url()}/join/#{tournament.invite_code}"

    tournament
    |> Emails.tournament_invite_email(invitee_email, invite_url)
    |> Mailer.deliver()
  end

  def send_game_started_email(tournament) do
    # Callers hand us whatever struct they had — often one straight from an
    # UPDATE, with no associations loaded — so load the participants here
    # rather than walking an %Ecto.Association.NotLoaded{}.
    loaded = Vector.Tournaments.get_tournament!(tournament.id)
    session = List.first(Vector.Games.list_sessions_for_tournament(loaded.id))

    if session do
      for participant <- loaded.participants do
        user = participant.user
        user |> Emails.game_started_email(loaded, session.id) |> Mailer.deliver()
      end
    end
  end

  def send_game_result_email(tournament, winner_id) do
    for participant <- tournament.participants do
      user = participant.user
      won = user.id == winner_id
      user |> Emails.game_result_email(tournament, won) |> Mailer.deliver()
    end
  end

  defp app_url do
    Application.get_env(:vector, :app_url, "http://localhost:3000")
  end
end
