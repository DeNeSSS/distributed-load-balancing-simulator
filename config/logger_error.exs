import Config

error_log_path = "log/error.log"
File.mkdir_p!("log")
File.rm(error_log_path)

config :server_node,
       :error_file_handler,
       {:handler, :error_file_handler, :logger_std_h,
        %{
          level: :warning,
          config: %{
            file: String.to_charlist(error_log_path),
            max_no_bytes: 10_485_760,
            max_no_files: 10,
            compress_on_rotate: true
          },
          formatter:
            Logger.Formatter.new(
              format: "$time [$node] $metadata[$level] $message\n",
              metadata: [:node, :request_id]
            )
        }}
