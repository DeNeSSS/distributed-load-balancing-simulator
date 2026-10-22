import Config

node_name = String.split("#{node()}", "@") |> List.first()

info_log_path = "log/#{node_name}_app.log"
File.mkdir_p!("log")
File.rm(info_log_path)

config :server_node,
       :info_file_handler,
       {:handler, :info_file_handler, :logger_std_h,
        %{
          level: :info,
          filters: [
            {:only_info,
             {fn log_event, _extra ->
                if log_event.level == :info do
                  log_event
                else
                  :stop
                end
              end, []}}
          ],
          config: %{
            file: String.to_charlist(info_log_path),
            max_no_bytes: 10_485_760,
            max_no_files: 10,
            compress_on_rotate: true
          },
          formatter:
            Logger.Formatter.new(
              format: "$time $metadata[$level] $message\n",
              metadata: [:node, :request_id]
            )
        }}
