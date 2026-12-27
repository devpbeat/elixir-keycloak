{:ok, _} = Application.ensure_all_started([:phoenix, :jose])
ExUnit.start(capture_log: true)
