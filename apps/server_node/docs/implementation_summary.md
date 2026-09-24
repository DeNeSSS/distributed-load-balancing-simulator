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

## Indítási folyamat

Az `Application` callback az alábbi supervisor-fát indítja:

```text
ServerNode.Supervisor
├── ServerNode.Cluster
├── ServerNode.TaskSupervisor
└── ServerNode
```

Az `start.sh` az IEx előtt beállítja az Erlang rövid node-nevét
és a cookie-t, majd a projekt gyökeréhez képest az app könyvtárából futtatja a
Mix-et. Emiatt a script nem függ a hívó shell aktuális munkakönyvtárától.

```sh
./apps/server_node/start.sh worker1
DISTLB_COOKIE=my-cookie ./apps/server_node/start.sh worker2
```

Klaszter használatakor minden node-nak azonos cookie-t kell használnia. A
`ServerNode.connect/1` kapcsolatot kezdeményez a megadott peer felé, a
`ServerNode.peers/0` pedig a sikeresen kapcsolódott node-ok listáját adja vissza.

## Kérés életciklusa

1. A kliens meghívja a `ServerNode.submit/2` függvényt.
2. A `ServerNode` ellenőrzi a task modult.
3. A `:node` opció közvetlen célpontot választ; ennek hiányában a peer-lista és
  a konfigurált load-balancer választ cél node-ot.
4. Lokális cél esetén közvetlenül meghívódik az `execute/1`, távoli cél esetén
  `:rpc.call/4` továbbítja a kérést.
5. A hívó `{:ok, result}` vagy `{:error, reason}` eredményt kap.

## Hibakezelési határok

- Ismeretlen vagy hibás task esetén `{:error, {:invalid_task, module}}` adódik.
- Hibás load-balancer konfiguráció esetén a `ServerNode` nem indul el.
- Sikertelen távoli RPC esetén `{:error, {:remote_call_failed, reason}}` adódik.
- A BEAM node-disztribúció indítása nélkül a peer-kapcsolat
  `:distribution_not_started` hibával térhet vissza.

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