defmodule Ticketing.QueueBuildProfile do
  @moduledoc false

  alias Mix.Dep.Lock

  @profile_path Path.join(__DIR__, "queue_build_profile.json")
  @modules %{
    oban: [Oban.Engines.Basic, Oban.Queues.Executor, Oban.Queues.Producer],
    ash_oban: [
      AshOban,
      AshOban.Transformers.DefineActionWorkers,
      AshOban.Transformers.DefineSchedulers
    ]
  }

  def profile, do: @profile_path |> File.read!() |> JSON.decode!()

  def verify(profile \\ profile()) do
    lock = Lock.read()

    Enum.all?(@modules, fn {app, modules} ->
      with %{
             "version" => version,
             "inner_checksum" => inner,
             "outer_checksum" => outer,
             "sources" => sources
           }
           when is_map(sources) <- profile[Atom.to_string(app)],
           {:hex, ^app, ^version, ^inner, _, _, "hexpm", ^outer} <- lock[app],
           true <- to_string(Application.spec(app, :vsn)) == version,
           true <- map_size(sources) == length(modules) do
        Enum.all?(modules, &qualified_source?(&1, app, sources))
      else
        _ -> false
      end
    end)
  end

  defp qualified_source?(module, app, sources) do
    root = Path.expand("deps/#{app}")

    with true <- Code.ensure_loaded?(module),
         ^app <- Application.get_application(module),
         source when is_list(source) <- module.module_info(:compile)[:source],
         path = Path.relative_to(List.to_string(source), root),
         digest when is_binary(digest) <- sources[path],
         {:ok, bytes} <- File.read(Path.join(root, path)) do
      Base.encode16(:crypto.hash(:sha256, bytes), case: :lower) == digest
    else
      _ -> false
    end
  end
end
