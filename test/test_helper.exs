# Fail every suite (and inherited CLI child) on unexpected validator rescues.
System.put_env("SELECTO_DOMAIN_CHECK_RAISE_ON_RESCUE", "1")

ExUnit.start()
