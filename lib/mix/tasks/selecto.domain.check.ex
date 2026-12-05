defmodule Mix.Tasks.Selecto.Domain.Check do
  @shortdoc "Check authored domain JSON offline"
  @moduledoc """
  Checks authored domain documents with the host's `Selecto.Domain.check/2`.

      mix selecto.domain.check --format json [--strict] [--adapter-config FILE] FILE...

  Exit 0 means valid (warnings allowed), 1 means errors or strict warnings,
  and 2 means usage, unreadable input, or refused adapter configuration.
  Nonzero statuses use Mix's `exit({:shutdown, code})`, so callers running the
  task in-process should catch exits. Strict changes only the exit status.
  Compilation and build-lock messages are sent to stderr, keeping JSON stdout
  parseable even when the host needs rebuilding. As with other dependency
  tasks, a fresh host first prepares the task package with `mix deps.get` and
  `mix compile`; Mix can print dependency bootstrap output before loading it.
  No host application or database is started. Exported normalized envelopes
  use `mix selecto.domain.artifact.check` instead.
  """
  use Mix.Task

  @impl Mix.Task
  def run(args) do
    # Compilation and lock notices must not precede the JSON value on stdout.
    # Compiler workers inherit the group leader when spawned, so this also
    # redirects their output and retains compiler errors.
    leader = Process.group_leader()

    try do
      Process.group_leader(self(), Process.whereis(:standard_error))
      Mix.Task.run("compile")
    after
      Process.group_leader(self(), leader)
    end

    unless Code.ensure_loaded?(Selecto.Domain) and
             function_exported?(Selecto.Domain, :check, 2) and
             function_exported?(Selecto.Domain, :check_adapter_config, 1),
           do: usage("This task requires a host Selecto runtime with the domain-check API")

    SelectoMix.DomainCheckCLI.run(args)
  end

  defp usage(message) do
    IO.puts(:stderr, message)
    exit({:shutdown, 2})
  end
end
