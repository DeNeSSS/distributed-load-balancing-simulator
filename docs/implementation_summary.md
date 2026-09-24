# Server node megvalósítási összefoglaló

## Cél

A `server_node` alkalmazás egy OTP-alapú, bővíthető elosztott végrehajtási
csomópont alapját adja. A csomópont önállóan képes feladatot végrehajtani, és
Erlang node-kapcsolaton keresztül más BEAM node-ra is továbbíthatja azt.

## Fő komponensek

- **`ServerNode`**: a publikus API és a dispatch állapotát kezelő GenServer.
  A `start_link/1`, `connect/1`, `peers/0` és `submit/2` függvényekkel
  használható.
- **`ServerNode.Cluster`**: a `Node.connect/1` hívásokat kezeli, és nyilvántartja
  a sikeresen kapcsolódott peer node-okat.
- **`ServerNode.Application`**: one-for-one supervisor alatt indítja a cluster
  kezelőt, a task supervisort és a server GenServert.

Az umbrella további appjai:

- **`task`**: a `ServerNode.Task` task interface és a `ServerNode.Task.Echo`
  alapimplementáció. Az `execute/1` bemenete és kimenete tetszőleges Elixir
  term lehet.
- **`load_balancer`**: a `ServerNode.LoadBalancer` állapotmentes interface és
  a `ServerNode.LoadBalancer.ConsistentHash` stratégia.
- **`data_generator`**: `DataGenerator.generate/1` segítségével teszt- és
  terhelési kéréseket állít elő.

`server_node` compile-time függősége a `task` és a `load_balancer` appokra
mutat, az umbrella pedig mind a négy appot együtt kezeli.

## Használat

```elixir
{:ok, _} = ServerNode.connect(:worker@host)
{:ok, result} = ServerNode.submit(%{edges: edges}, key: :graph_1)
```

Egyedi task vagy load-balancer a `ServerNode.start_link/1` opcióival adható meg:

```elixir
ServerNode.start_link(task: MyTask, load_balancer: MyBalancer)
```

## Korlátok és következő lépések

Ez a változat a BEAM elosztást és a routing szerződéseit biztosítja. A projekt
tervében szereplő gossip állapotterjesztés, node-failure failover,
work-stealing, backpressure és Phoenix LiveView monitorozás további rétegként
építhető rá. A jelenlegi hash-stratégia egyszerű determinisztikus prototípus;
valódi konzisztens hash-gyűrűhöz virtual node-ok és kiesés utáni újraelosztási
politika szükséges.