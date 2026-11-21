# Distlb

Elixir umbrella projekt egy elosztott feladat-végrehajtó klaszterhez. A
projektben minden fő felelősség külön OTP alkalmazásban található, az umbrella
pedig közös fordítási, függőség- és tesztelési környezetet biztosít.

## Előfeltételek

- Elixir `~> 1.20`
- Erlang/OTP a telepített Elixir verzióhoz
- elérhető `mix` és `iex` parancs

Az umbrella függőségei a repository `deps/` könyvtárába kerülnek. A projekt
első használata előtt futtasd:

```sh
mix deps.get
mix compile
```

## Appok

- `generator`: teszt- és terhelési kérések generálása.
- `task`: a feladatok `execute/1` szerződése és az alap `Echo` task.
- `load_balancer`: a node-választási szerződés és a `ConsistentHash` stratégia.
- `server_node`: klaszterkapcsolatok, dispatch és távoli task-végrehajtás.

### Függőségi irányok

```text
generator       task
											 ^
											 |
load_balancer ---------+----> server_node
```

Pontosabban a `server_node` függ a `task` és a `load_balancer` appoktól. A
`generator` önálló, ezért tesztadatok vagy terhelési kérések előállítására
használható anélkül, hogy a klaszter futna.

## Futtatás

### Egy node indítása

A `server_node` apphoz tartozó indítóscript a repository gyökeréből és más
munkakönyvtárból is futtatható:

```sh
./start.sh worker1
```

Ez egy elosztott IEx shellt indít `worker1@HOSTNAME` néven, a `distlb`
cookie-val. A cookie felülírható környezeti változóval:

```sh
DISTLB_COOKIE=my-cookie ./start.sh worker1
```

Két node ugyanazzal a cookie-val kapcsolható össze. A második terminálban:

```sh
./start.sh worker2
```

Ezután valamelyik IEx shellben:

```elixir
ServerNode.connect(:worker2@hostname)
ServerNode.peers()
ServerNode.submit(%{value: 42}, key: "session-1")
```

### Hot code reload fejlesztés közben

Az `./start.sh` fejlesztői Mix környezetben indul, ezért automatikusan elindul
a projektben lévő ExSync watcher is. A fejlesztői fordításból a protokoll-
konszolidáció ki van kapcsolva, mert az ExSync 0.4.1 nem tudja biztonságosan
újratölteni a konszolidált beam fájlokat. Az `apps/` alatti `.ex` és `.exs` fájlok
mentése után legfeljebb egy másodpercen belül újrafordítja és betölti a
módosult modulokat az adott futó node-ba. Több node esetén minden node-ot a
saját termináljában kell `./start.sh`-tal indítani, így mindegyik külön figyeli
a fájlokat.

A `Generator` és a `ServerNode` leálláskor JSON Lines formátumú mérési fájlt ír a
`measurements/` könyvtárba. Az egy leállításhoz tartozó fájlok ugyanabba, az UTC
időpont másodpercére pontosított nevű almappába kerülnek. A fájl neve a node
`@` előtti nevéből áll, így Pythonban közvetlenül feldolgozható:

```python
import json

with open("measurements/20261105T141442Z/worker1.json") as file:
    measurement = json.loads(file.readline())
```

Az alapértelmezett könyvtár a `DISTLB_MEASUREMENT_DIR` környezeti változóval
felülírható.

### Interaktív mérési dashboard

A mérési fájlokból interaktív HTML dashboard készíthető. A script a megadott
könyvtár teljes alkönyvtár-fáját rekurzívan bejárja, így a mérések több
almappába rendezhetők. A `generator` rekordból számolja a válaszidőket, a
worker rekordokból pedig a szerver-kihasználtságot:

```sh
python3 -m pip install -r requirements.txt
python3 scripts/plot_measurements.py measurements -o measurements.html
```

Alapértelmezésben a timeout-határ 5000 ms. Ez és az egy futáshoz tartozó
fájlok időablaka felülírható:

```sh
python3 scripts/plot_measurements.py measurements \
  --timeout-ms 1200 --group-window 10 -o measurements.html
```

A második mutató a válaszidő és a `hop_count` szorzatának összege, vagyis a
hop-súlyozott teljes utazási idő. A létrejött `measurements.html` böngészőben
interaktívan nagyítható és hover-információkat tartalmaz.

Ez fejlesztői újratöltés, nem teljes alkalmazás-újraindítás: az új kód csak az
új hívásokra érvényes, a már futó folyamatok állapota megmarad. Supervisor,
alkalmazásindítási vagy konfigurációs változás után indítsd újra az érintett
node-ot.

Az Erlang node-név host része a gép tényleges hostname-je legyen. A kapcsolat
csak akkor működik, ha a node-ok hálózaton elérik egymást, és ugyanazt a cookie-t
használják.

### Közvetlen Mix használat

Az összes app fordítása és tesztelése az umbrella gyökeréből történik:

```sh
mix compile
mix test
mix format --check-formatted
```

Interaktív `server_node` shell indítható közvetlenül is az app könyvtárából:

```sh
cd apps/server_node
iex --sname worker1 --cookie distlb -S mix
```

## Adatgenerálás

### Hagyományos load-balancer hálózat

A teljes, többterminálos hálózat a projekt gyökeréből indítható:

```sh
./scripts/classic_load_balancer_start.sh 3 round_robin 20
```

Az első paraméter a `no_load_balance` worker node-ok száma, a második a központi
node stratégiája (`consistent_hash`, `round_robin` vagy `no_load_balance`), a
harmadik pedig a generált kérések száma. A script a worker node-okat egy
terminál külön füleiben, a load balancert és a data generatort külön
terminálablakban indítja, majd a központi node összekapcsolódik az összes
workerrel.

A szerepkörök külön is indíthatók:

```sh
./scripts/server_node_start.sh worker1 no_load_balance
./scripts/load_balancer_start.sh load_balancer round_robin
./scripts/generator_start.sh generator
```

A worker és a load balancer a `server_node` applicationt indítja, a data
generator pedig csak a `generator` applicationt. Az umbrella többi
applicationje nem indul el automatikusan.

A `generator` app `Generator.generate/1` függvénye kéréseket állít
elő. Minden kérés tartalmaz egy pozitív azonosítót, routing kulcsot és payloadot:

```elixir
Generator.generate(2)
# [
#   %{id: 123, key: "request-1", payload: %{sequence: 1}},
#   %{id: 456, key: "request-2", payload: %{sequence: 2}}
# ]
```

Az azonosítók futásonként változnak, a `key` és a `sequence` viszont a kért
pozícióból származik, ezért a generált adatok routing-tesztekben is használhatók.

## Projektstruktúra

```text
apps/
	generator/  # teszt- és terhelési adatok
	load_balancer/   # node-választási stratégia
	server_node/     # klaszter és task-dispatch
	task/            # task interface és alap taskok
config/            # közös umbrella konfiguráció
mix.exs            # umbrella projekt
```

## Ellenőrzés

```sh
mix test
```
