# Authored-domain CLI integration host

This fixture compiles the real core and task packages together. It does not
start a host application or connect to a database. Set `SELECTO_LIVE_SELECTO`
to the core worktree (the default is the sibling `selecto` directory).

Run `mix deps.get --locked` in this directory before the selecto_mix suite or
the certification harness's domain-check CLI observer. The fixture lock belongs
to this host. `mix selecto.domain.check --format json FILE` runs the shipped
Mix task as a process and preserves its 0/1/2 statuses.
