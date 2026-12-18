defmodule VectorWeb.Cors do
  @moduledoc """
  Resolves the CORS origin allow-list for `CORSPlug`.

  `plug CORSPlug` in the endpoint is initialised at *compile* time under
  `MIX_ENV=prod` (Phoenix sets `:plug_init_mode` to `:compile` there), and
  `CORSPlug.init/1` is what reads `Application.get_all_env(:cors_plug)`. So
  anything written to `config :cors_plug` from `runtime.exs` is never seen —
  the build bakes in whatever `config.exs` held and every response comes back
  with `access-control-allow-origin: *`.

  `CORSPlug` does accept a zero-arity function for `:origin`, which it calls on
  each request, so that is the only hook through which the deployed
  environment can actually influence the header. The endpoint passes
  `&allowed_origins/0`; the value itself is put in place by `runtime.exs` from
  `ALLOWED_ORIGINS`.
  """

  # Dev and test run the frontend from Vite on :3000 and talk to :4000
  # directly, so the fallback keeps local work going without any env var.
  @default_origins ["http://localhost:3000", "http://localhost:5173", "http://localhost:4000"]

  @doc """
  The origins permitted to make cross-origin calls, newest config wins.

  Returns a list; `CORSPlug` echoes back the request's `Origin` only when it is
  a member, and omits the CORS headers entirely otherwise.
  """
  @spec allowed_origins() :: [String.t()]
  def allowed_origins do
    Application.get_env(:vector, :allowed_origins, @default_origins)
  end
end
