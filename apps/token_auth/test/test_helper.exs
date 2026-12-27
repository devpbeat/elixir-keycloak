{:ok, _} = Application.ensure_all_started(:jose)
ExUnit.start(capture_log: true)
