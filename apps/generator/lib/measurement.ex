defmodule Generator.Measurement do
  @moduledoc false

  require Logger

  @measurement_dir "measurements"

  @spec write(module(), term(), term()) :: :ok | {:error, term()}
  def write(component, _reason, state) do
    timestamp = DateTime.utc_now()
    root_directory = System.get_env("DISTLB_MEASUREMENT_DIR", @measurement_dir)
    subdirectory = format_timestamp(timestamp)

    directory =
      case System.get_env("DISTLB_MEASUREMENT_RUN_DIR") do
        nil -> Path.join(root_directory, subdirectory)
        run_directory -> run_directory
      end

    filename = "#{node_name(node())}.json"
    path = Path.join(directory, filename)

    record = %{
      "component" => inspect(component),
      "node" => Atom.to_string(node()),
      "timestamp" => DateTime.to_iso8601(timestamp),
      "state" => normalize(state)
    }

    with :ok <- File.mkdir_p(directory),
         {:ok, json} <- encode(record),
         :ok <- File.write(path, json) do
      Logger.info("Wrote generator termination measurement to #{path}")
      :ok
    else
      {:error, reason} = error ->
        Logger.error(
          "Failed to write generator termination measurement to #{path}: #{inspect(reason)}"
        )

        error
    end
  end

  defp encode(record) do
    {:ok, IO.iodata_to_binary(:json.format(record))}
  end

  defp normalize(%DateTime{} = datetime), do: DateTime.to_iso8601(datetime)
  defp normalize(%_{} = struct), do: normalize(Map.from_struct(struct))
  defp normalize(value) when is_map(value), do: Map.new(value, &normalize_map_entry/1)
  defp normalize(value) when is_tuple(value), do: value |> Tuple.to_list() |> Enum.map(&normalize/1)
  defp normalize(value) when is_list(value), do: Enum.map(value, &normalize/1)
  defp normalize(value) when is_atom(value), do: Atom.to_string(value)
  defp normalize(value) when is_function(value), do: inspect(value)
  defp normalize(value) when is_pid(value), do: inspect(value)
  defp normalize(value) when is_reference(value), do: inspect(value)
  defp normalize(value), do: value

  defp normalize_map_entry({key, value}) do
    {normalize_key(key), normalize(value)}
  end

  defp normalize_key(key) when is_binary(key), do: key
  defp normalize_key(key) when is_atom(key), do: Atom.to_string(key)
  defp normalize_key(key), do: inspect(key)

  defp node_name(node) do
    node
    |> Atom.to_string()
    |> String.split("@", parts: 2)
    |> List.first()
  end

  defp format_timestamp(timestamp) do
    timestamp
    |> DateTime.truncate(:second)
    |> DateTime.to_iso8601()
    |> String.replace(~r/[-:]/, "")
  end
end
