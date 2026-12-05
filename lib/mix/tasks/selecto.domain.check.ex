defmodule Mix.Tasks.Selecto.Domain.Check do
  @shortdoc "Check authored domain JSON offline"
  @moduledoc """
  Checks authored domain documents with the host's `Selecto.Domain.check/2`.

      mix selecto.domain.check --format json [--strict] [--adapter-config FILE] FILE...

  Exit 0 means valid (warnings allowed), 1 means errors or strict warnings,
  and 2 means usage, unreadable input, or refused adapter configuration.
  Nonzero statuses use Mix's `exit({:shutdown, code})`, so callers running the
  task in-process should catch exits. Strict changes only the exit status.
  No host application or database is started. Exported normalized envelopes
  use `mix selecto.domain.artifact.check` instead.
  """
  use Mix.Task

  @requirements ["compile"]

  @impl Mix.Task
  def run(args) do
    case Code.ensure_loaded(Selecto.Domain) do
      {:module, _} -> :ok
      _ -> usage("This task requires a host Selecto runtime")
    end

    SelectoMix.DomainCheckCLI.run(args)
  end

  defp usage(message) do
    IO.puts(:stderr, message)
    exit({:shutdown, 2})
  end
end
