defmodule SelectoMix.Stdout do
  @moduledoc false

  # The VM takes standard output's encoding from the locale, so under LANG=C a
  # JSON or source artifact would lose its non-ASCII text. Artifacts are always
  # UTF-8; the device's own setting is put back afterwards.
  def write(text) do
    device = Process.group_leader()

    with options when is_list(options) <- :io.getopts(device),
         encoding when encoding not in [nil, :unicode, :utf8] <- options[:encoding],
         :ok <- :io.setopts(device, encoding: :unicode) do
      try do
        IO.write(device, text)
      after
        :io.setopts(device, encoding: encoding)
      end
    else
      _ -> IO.write(device, text)
    end
  end
end
