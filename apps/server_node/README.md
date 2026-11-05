# ServerNode

Az alkalmazás egy OTP-alapú, elosztott task-végrehajtó node. A node saját
feladatot hajt végre, vagy Erlang node-kapcsolaton keresztül egy kiválasztott
peerre továbbítja azt.

## Felelősség

- `ServerNode`: a dispatch állapotát és a publikus API-t kezelő `GenServer`.
- `ServerNode.Cluster`: a peer node-okhoz tartozó `Node.connect/1` műveleteket
  és a sikeres kapcsolatokat kezeli.
- `ServerNode.Application`: elindítja a cluster kezelőt, a task supervisort és
  a dispatch `GenServer`-t.

A task interface a `task` appban, a load-balancer interface pedig a
`load_balancer` appban található. Ezek külön umbrella appok, de az API-k azért
maradtak `ServerNode.Task` és `ServerNode.LoadBalancer` név alatt, hogy a task
és routing implementációk egyértelműen a server node protokolljához tartozzanak.

## Indítás

A repository gyökeréből:

```sh
./start.sh worker1
```

A script kötelezően egy rövid node-nevet vár. A teljes Erlang node-név például
`worker1@hostname` lesz. A cookie alapértelmezett értéke `distlb`, de a
`DISTLB_COOKIE` változóval beállítható:

```sh
DISTLB_COOKIE=local-secret ./start.sh worker1
```

Két futó node összekapcsolása:

```elixir
ServerNode.connect(:worker2@hostname)
ServerNode.peers()
```

## API

### `ServerNode.start_link/1`

A supervisor ezt az alapértelmezett konfigurációval automatikusan elindítja.
Egyedi task vagy balancer közvetlen indításkor adható meg:

```elixir
ServerNode.start_link(
  task: MyTask,
  load_balancer: MyBalancer
)
```

Mindkét modulnak a saját interface-ét kell implementálnia. Hibás modul esetén
a process indulása `{:error, reason}` eredménnyel meghiúsul.

### `ServerNode.submit/2`

```elixir
ServerNode.submit(payload, options \\ [])
```

Lehetséges opciók:

- `:task`: az alapértelmezett task felülírása az adott kéréshez.
- `:key`: stabil routing kulcs a load-balancer számára.
- `:request_id`: fallback kulcs, ha `:key` nincs megadva.
- `:node`: közvetlen cél node; ilyenkor nincs load-balancer választás.

Példa:

```elixir
ServerNode.submit(%{edges: edges}, key: :graph_1)
ServerNode.submit(:payload, node: node())

# rövid forma közvetlen node-célzáshoz
ServerNode.submit(:payload, node())
```

Minden submit metadata-ja tartalmazza a `:hop_count` mezőt; ha a beküldő nem
adja meg, `0` értékkel inicializálódik, majd minden távoli továbbadáskor nő
eggyel. A teljes metadata a load-balancer paramétereinek `:metadata` mezőjében
érhető el, és a server node a request részeként (`:id`, `:payload`,
`:metadata`) tárolja.

A lokális végrehajtás `{:ok, result}`, a validációs vagy távoli RPC hiba
`{:error, reason}` eredményt ad.

Hibás második paraméter esetén a függvény `{:error, {:invalid_options, value}}`
értéket ad vissza, és a `ServerNode` processz futva marad. Ha a cél node nem
érhető el, a válasz `{:error, {:remote_call_failed, :nodedown}}` lehet; ilyenkor
ellenőrizd, hogy a cél IEx ugyanazzal a cookie-val és pontos node-névvel fut-e.

## Routing és feladatok

A `load_balancer` app jelenlegi stratégiája a
`ServerNode.LoadBalancer.ConsistentHash`. Ez a kulcs és az aktuális node-lista
alapján determinisztikusan választ node-ot. A stratégia jelenleg egyszerű
hash-alapú prototípus, nem teljes virtual-node-os konzisztens hash-gyűrű.

Új stratégia:

```elixir
defmodule MyBalancer do
  @behaviour ServerNode.LoadBalancer

  @impl true
  def select_node(nodes, _key), do: hd(nodes)
end
```

Új task:

```elixir
defmodule MyTask do
  @behaviour ServerNode.Task

  @impl true
  def execute(payload), do: payload
end
```

Távoli végrehajtásnál a task modulnak a cél node-on is betöltve kell lennie, és
a payloadnak Erlang termként továbbíthatónak kell lennie.

## Tesztelés

Az umbrella gyökeréből:

```sh
mix compile
mix test
mix format --check-formatted
```

Az alkalmazás jelenlegi tesztjei a lokális végrehajtást, determinisztikus
routingot, hibás task-validációt és a peer-lista lekérdezését fedik le.
