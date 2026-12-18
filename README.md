# Distributed load balancing simulator (Distlb)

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

A mérési fájlokból interaktív HTML dashboard készíthető. A script a kiválasztott
méréskönyvtár teljes alkönyvtár-fáját bejárja; így a `repeat-*` könyvtárakban
lévő új mérésszerkezet is feldolgozható. Az áttekintés mellett worker-
kihasználtságot, worker-elosztást, overheadet, hop countot, válaszidőt és
worker-aktivitást mutat:

```sh
python3 -m pip install -r python_scripts/requirements.txt
python3 python_scripts/main.py --dir measurements/<datum>/<mod>/<algoritmus>/<meres>/repeat-01 \
  -o plots/measurement.html
```

Az egyedi hop count- és válaszidőgrafikon időtengelye az első `received`
eseménytől indul. A report a `plots/` könyvtárba íródik, a forrás
méréskönyvtárakat nem nevezi át.

Több mérés összevetéséhez indítsd a külön reportkészítőt. Először kiválaszthatók
a mérési futások, majd az összehasonlítandó mutatók:

```sh
python3 python_scripts/comparison_report.py
```

A válaszidő, hop count, overhead és átlagos worker-kihasználtság másodpercenkénti
átlagként kerül egymás mellé. A parancssori opciókkal nem interaktívan is
futtatható, például:

```sh
python3 python_scripts/comparison_report.py --dir measurements --runs 1,3 \
  --metrics response_time,hop_count,overhead,utilization -o plots/compare.html
```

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
./scripts/classic_lb_start.sh -w 3 -l round_robin -r 20 -t 10
```

Az `-w` a `no_load_balance` worker node-ok számát, az `-l` a központi node
stratégiáját (`round_robin`, `weighted_round_robin` vagy `ip_hash`), az `-r`
pedig a generált kérések számát adja meg.
A forgalom alapértelmezésben azonnal indul; a `-t TPS` ezt a darabszámot a
megadott TPS-sel ütemezi, a `-d DURATION_SECONDS` pedig a kéréseket a megadott
időtartam alatt küldi el. Ha mindkét opciót megadod, a TPS érvényesül, és
figyelmeztetést kapsz. A script a worker node-okat egy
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

A `dist` könyvtárban lévő elosztott load balancer stratégiákkal külön
tesztklaszter indítható:

```sh
./scripts/dist_lb_start.sh -w 3 -l dynamic_poll_pull -r 30 -t 10
```

A `-l` értéke `dynamic_poll_pull`, `dynamic_poll_push`, `periodic_poll_pull`
vagy `periodic_poll_push` lehet. A forgalom alapértelmezésben `-r` darab
kérést küld azonnal; a `-t TPS` ezt a darabszámot a megadott TPS-sel ütemezi,
a `-d DURATION_SECONDS` pedig a darabszámot a megadott másodperc alatt küldi
el. Ha a `-t` és a `-d` is szerepel, a TPS az irányadó, és a script figyelmeztet
az időtartam figyelmen kívül hagyására.

A pull stratégiák steal esetén a distributed pull működését használják. A `-R`
kapcsoló állítja a worker-választáshoz használt mérőszámot:
`queue`, `last_x_average` (a legutóbbi kérések válaszidejének átlaga) vagy
`avg_response_time` (a teljes futás átlaga). A `last_x_response_time` belső
mérőszámnév, `-R` értékként nem használható. A `run_all_basic_tests.sh` a
négy polling-alapú distributed stratégiát a három mérőszámmal, a külön
delegátort pedig mindhárom klasszikus stratégiával futtatja.

A classic standard tesztben a `LoadBalancer.ClassicPeriodicPollPush` is
szerepel `queue`, `last_x_average` és `avg_response_time` beállítással. Ez a
stratégia periodikusan frissített mérőszámok alapján választ worker node-ot,
task stealing nélkül.

A `ServerNode` a load balancer `select_node/3` függvényét felügyelt Taskban
futtatja, ezért a peer-metrikákra várakozás közben a GenServer más üzeneteket is
kezelhet. Egy node-on egyszerre egy útvonalválasztás fut; a további kérések
sorba kerülnek, így a load balancer állapotfrissítései sorrendben maradnak. A
Task eredményét a `ServerNode` GenServer üzenetben dolgozza fel.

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
