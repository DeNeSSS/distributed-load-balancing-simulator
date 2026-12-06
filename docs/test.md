# Terheléses tesztterv

## Cél és összehasonlítási szabályok

A terv két szintű:

1. **Közös alapszett:** minden vizsgált load-balancer algoritmuson ugyanaz a négy futás.
2. **Algoritmus-összehasonlító bővítés:** az alapszett mellé három célzott teszt, a kiválasztott algoritmusokra.

A vegyes kapacitású klaszter 90%, 100% és 120%-os futásai egy tesztszcenáriót
alkotnak három terhelési ponttal. Így az alapszett három szcenárió, összesen
négy külön futás.

Az összehasonlíthatósághoz egy adott klasztertopológiánál minden algoritmus
ugyanazt a TPS-t, taskidő-sorozatot, futási időt és véletlen seedet kapja.
Algoritmusonként külön kapacitáshoz igazítani a TPS-t nem szabad, mert akkor
nem azonos terhelés mellett hasonlítanánk össze őket.

## Rögzített beállítások

- **Task:** `Request.Task.Timer`.
- **Kérés payloadja:** a task futási ideje másodpercben.
- **Normál véletlen taskidő:** egyenletes eloszlás 50–150 ms között, 100 ms
  átlaggal.
- **Nagyon változó taskidő:** a kérések 90%-a 10 ms, 10%-a 910 ms; átlaga
  szintén 100 ms, de nagy a szórása.
- **Taskidő-sorozat:** futásonként előre generált, rögzített seedű sorozat.
  Ugyanazt a sorozatot kell újrajátszani minden algoritmusnál.
- **Rövidített futás:** az eredeti tervhez képest minden fázis kérésmennyisége
  negyedére csökkent; a TPS változatlan, így a terhelési arány nem változik.
  Emiatt a bemelegítés 3.75, a mért szakasz 15 másodperc.
- **Ismétlés:** legalább 3 mérés minden beállításból; az ismétlések között
  várj a kéréssor kiürüléséig, majd további 30 másodpercet.
- **Összehasonlítás:** ugyanazon gép-/VM-konfiguráció, Elixir/OTP-verzió,
  task, logolás és mérési beállítások mellett.

A taskidő azonos átlagú legyen, így a kapacitások összevethetők. A payloadot
milliszekundumról másodpercre kell konvertálni, például `100 ms = 0.1`.

## Kapacitás és TPS kiszámítása

100 ms átlagos taskidővel, `max_load=1` mellett egy worker elméleti
kapacitásbecslése 10 kérés/s. Ez csak kiinduló becslés; a tényleges kapacitást
terheléses próbaméréssel kell meghatározni.

Jelölje `C_topológia` az adott worker-topológia mért referencia-kapacitását
kérés/s-ban. A referencia-kapacitást egyszer, a `dynamic_poll_pull`
referenciaalgoritmussal mérd meg: az a legnagyobb TPS legyen, amelyet 60
másodpercig stabilan tart, növekvő várakozósor és hibás/kimaradó kérések nélkül.
Az alapszett összes algoritmusánál ugyanazt a kapacitásértéket és abból
számított TPS-t használd.

| Topológia | Elméleti becslés | 90% | 100% | 120% |
|---|---:|---:|---:|---:|
| 3 egyforma worker, `max_load=1` | 30 TPS | 27 TPS | 30 TPS | 36 TPS |
| 10 egyforma worker, `max_load=1` | 100 TPS | 90 TPS | 100 TPS | 120 TPS |
| 6 alap + 2 kétszeres + 2 háromszoros kapacitású worker | 160 TPS | 144 TPS | 160 TPS | 192 TPS |
| 6 × `max_load=1`, 2 × `max_load=4`, 2 × `max_load=6` | 260 TPS | 234 TPS | 260 TPS | 312 TPS |

A táblázat TPS-ei **elméleti induló értékek**. A végleges értékeket a
referencia-kapacitáshoz igazítsd:

```text
TPS = kerekítés(C_topológia × terhelési arány)
kérésszám 15 másodpercre = TPS × 15
```

Például, ha a vegyes klaszter mért `C_topológia` értéke 150 TPS, akkor a három
terhelési pont 135, 150 és 180 TPS; a 15 másodperces kérésszámok rendre 2025,
2250 és 2700.

## Alapszett — minden algoritmusra

| Azonosító | Worker-topológia | Terhelés | Taskidő | Kiinduló érték (15 s) |
|---|---|---:|---|---|
| A | 3 egyforma worker, mind `max_load=1` | 90% | egyenletes 50–150 ms | 27 TPS, 405 kérés |
| B1 | 6 × `max_load=1`, 2 × `max_load=2`, 2 × `max_load=3` | 90% | egyenletes 50–150 ms | 144 TPS, 2160 kérés |
| B2 | ugyanaz a 10 worker | 100% | egyenletes 50–150 ms | 160 TPS, 2400 kérés |
| B3 | ugyanaz a 10 worker | 120% | egyenletes 50–150 ms | 192 TPS, 2880 kérés |

Az `A` futás azt mutatja meg, hogyan viselkedik az algoritmus kis klaszteren.
A `B1`–`B3` futások a vegyes kapacitású klaszteren mérik a normál terhelést,
a telítődést és a túlterhelést.

## Algoritmus-összehasonlító bővítés

Az alapszett négy futásán felül az alábbi három tesztet futtasd a kiválasztott
algoritmusokon:

| Azonosító | Worker-topológia | Terhelésprofil | Taskidő | Kiinduló érték |
|---|---|---|---|---|
| C | 10 egyforma worker, mind `max_load=1` | 120%, 15 s | egyenletes 50–150 ms | 120 TPS, 1800 kérés |
| D | 10 egyforma worker, mind `max_load=1` | 90% alap 5 s → 200% burst 1.25 s → 90% regenerálódás 7.5 s | egyenletes 50–150 ms | kb. 1375 kérés összesen |
| E | 6 × `max_load=1`, 2 × `max_load=4`, 2 × `max_load=6` | 120%, 15 s | 90% 10 ms / 10% 910 ms | 312 TPS, 4680 kérés |

A `D` bursttesztben a százalékok a 10 egyforma worker 100 TPS-es elméleti
kapacitásához viszonyulnak. A rövidített kérésmennyiséggel a 90%-os alapfázis
5 másodperc, a 200%-os burst 1.25 másodperc, a 90%-os regenerálódás pedig
7.5 másodperc. A záró 15 másodperces várakozás a sor kiürülését segíti.

A `C` teszt a 10 azonos kapacitású worker 120%-os túlterhelés alatti
viselkedését mutatja meg. Az `E` teszt a hosszú feladatok, a nagyobb
kapacitáskülönbség és a 120%-os terhelés együttes hatását vizsgálja. Az E
topológia elméleti kapacitása 260 TPS; a 80%-os bemelegítés 208 TPS és 780
kérés 3.75 másodperc alatt.

## Indítási paraméterek

Az indítóscript az alábbi új kapcsolókat támogatja:

```text
-l LOAD_BALANCER      Distributed stratégia: delegator, dynamic_poll_pull,
                      dynamic_poll_push, periodic_poll_pull vagy periodic_poll_push
-b CLASSIC_STRATEGY   A delegator klasszikus stratégiája: round_robin,
                      weighted_round_robin vagy ip_hash
-R ROUTE_BY            Worker-választási mód: queue, last_x_average vagy avg_response_time
-c WORKER_MAX_LOADS   Vesszővel elválasztott max_load minden workerhez, pl. 1,1,2
-e GENERATOR_EVAL     Elixir-kifejezés a generator node-on, a workerek regisztrálása után
```

A `-l` választja ki a distributed algoritmust; a `-R` annak mérőszámát adja
meg. A `-b` a `delegator` esetén választja ki, hogy a delegált klasszikus
stratégia `round_robin`, `weighted_round_robin` vagy `ip_hash` legyen.

### Teljes tesztszettek futtatása és kimeneti mappák

A négy alapszett-futtatást vagy a hét részletes futtatást egyetlen parancsból
lehet elindítani. A `--mode` (röviden `-m`) választja ki, hogy a klasszikus
központi load-balanceres vagy a dist peer-to-peer hálózat fusson. Alapértelmezés
a `dist`. A load-balancer nevét kötelező argumentumként add meg:

```sh
./scripts/run_basic_tests.sh LoadBalancer.DynamicPollPull
./scripts/run_detailed_tests.sh LoadBalancer.PeriodicPollPush
./scripts/run_basic_tests.sh --mode classic LoadBalancer.RoundRobin
./scripts/run_detailed_tests.sh -m classic LoadBalancer.SmoothWeightedRoundRobin
./scripts/run_basic_tests.sh --mode classic --repeats 5 LoadBalancer.RoundRobin
```

Az alapszett egyes forgatókönyvei a `-t` vagy `--tests` kapcsolóval
választhatók ki. A sorszámok: `1` small-3-workers, `2` mixed-90, `3`
mixed-100, `4` mixed-120. Vesszővel több sorszámot, kötőjellel tartományt
adhatsz meg:

```sh
./scripts/run_basic_tests.sh --tests 1,3-4 LoadBalancer.DynamicPollPull
./scripts/run_basic_tests.sh -i LoadBalancer.DynamicPollPull
```

A detailed tesztek ugyanígy választhatók a `run_detailed_tests.sh` scriptben:
`1` equal-10-workers-120, `2` burst, `3` variable-task-120.

```sh
./scripts/run_detailed_tests.sh --tests 1,3 LoadBalancer.DynamicPollPull
./scripts/run_detailed_tests.sh -i LoadBalancer.DynamicPollPull
```

Az `-i` vagy `--interactive` kilistázza a választható teszteket, majd bekéri a
futtatandó sorszámokat. Az interaktív és a `--tests` választás együtt nem
használható. A `-h` vagy `--help` mindhárom futtatónál megmutatja a kapcsolókat.

Az összes classic és dist load-balancer tesztjeit (alapszett és detailed
bővítés) egymás után futtasd ezzel:

```sh
./scripts/run_all_basic_tests.sh
```

A `run_all_basic_tests.sh` futtató tesztsorszámai: `1` small-3-workers, `2`
mixed-90, `3` mixed-100, `4` mixed-120, `5` equal-10-workers-120, `6` burst,
`7` variable-task-120. A kiválasztás mind az alapszett, mind a detailed
tesztekre érvényes; a két csoport sorszámait automatikusan a megfelelő
runnernek továbbítja. A szűrés minden, a `--mode` által kiválasztott
algoritmus-konfigurációra érvényes. A konfigurációk kiválasztásához használd a
`-C` kapcsolót; a script kilistázza például a `dist periodic poll pull queue`
konfigurációt is.
A `-c` konfiguráció-sorszámot vagy vesszővel, illetve tartománnyal megadott
sorszámlistát fogad. A `-i` ettől függetlenül a tesztforgatókönyvek közül
választ:

```sh
./scripts/run_all_basic_tests.sh --tests 1,3-5
./scripts/run_all_basic_tests.sh --mode dist -C
./scripts/run_all_basic_tests.sh --mode dist --configurations 11
./scripts/run_all_basic_tests.sh --mode classic -i
```

Alapértelmezésben mind a hét tesztet futtatja minden kiválasztott
konfiguráción. A konfigurációk alapértelmezett száma 23: a négy polling-alapú distributed
algoritmust három-három `-R` értékkel, a delegátort a négy klasszikus
stratégiával, a négy klasszikus algoritmust, valamint a klasszikus periodic
poll push stratégiát mindhárom mérőszámmal. Csak az egyik mód futtatásához,
illetve az ismétlésszám beállításához:

```sh
./scripts/run_all_basic_tests.sh --mode dist --repeats 1
./scripts/run_all_basic_tests.sh --mode classic --repeats 5
```

`dist` mód támogatott moduljai: `LoadBalancer.Delegator`,
`LoadBalancer.DynamicPollPull`,
`LoadBalancer.DynamicPollPush`, `LoadBalancer.PeriodicPollPull`,
`LoadBalancer.PeriodicPollPush`; rövid neveik: `dynamic_poll_pull`,
`dynamic_poll_push`, `periodic_poll_pull`, `periodic_poll_push`, `delegator`.

`classic` mód támogatott moduljai: `LoadBalancer.RoundRobin`,
`LoadBalancer.SmoothWeightedRoundRobin`, `LoadBalancer.IpHash`; rövid neveik:
`round_robin`, `weighted_round_robin`, `ip_hash`. Classic módban a `classic_lb_start.sh` központi
load-balancer node-ot indít, kapcsolódik a workerekhez, és a generator erre
a load-balancerre küldi a kéréseket. Dist módban a `dist_lb_start.sh`
peer-hálózatot állít fel, a generator pedig közvetlenül a worker node-okhoz
csatlakozik.

Distributed méréseknél a `-R queue`, `-R last_x_average` és
`-R avg_response_time` külön-külön futtatja az összes distributed stratégiát.
Ezek a stratégia saját kiválasztási módjai. A külön `delegator` algoritmus
viszont mindhárom klasszikus stratégiával lefut; ott a `-R` nem befolyásolja a
delegálást, amely a helyi queue küszöbéhez kötött.
A `-R last_x_response_time` nem érvényes kapcsolóérték; a legutóbbi kérések
átlagos válaszidejéhez a `-R last_x_average` nevet használd.

Minden mérés alapértelmezésben háromszor ismétlődik. Ezt a `-r` vagy
`--repeats` kapcsolóval adhatod meg; az érték pozitív egész legyen. Például
öt ismétléshez:

```sh
./scripts/run_basic_tests.sh --repeats 5 LoadBalancer.DynamicPollPull
```

Ha nincs megadva a kapcsoló, a `DISTLB_TEST_REPEATS` környezeti változó
használható alapérték felülírására; ennek hiányában három ismétlés fut.

A script megvárja az egyes tesztfázisok végét, szabályosan leállítja a saját,
egyedi előtaggal indított BEAM node-jait, majd ellenőrzi, hogy minden worker,
a generator és classic módban a központi load balancer mérési fájlja
elkészült-e. A `gnome-terminal` szükséges, mert a klaszter node-jai külön
terminálokban futnak. A rövidített futásokkal egy ismétlés nagyjából egy perc;
három ismétléssel az alapszett körülbelül 11–13, a részletes szett 19–22
percig tarthat.

A kimeneti könyvtárszerkezet:

```text
measurements/
  dynamic_poll_pull_dist_20261124T172500Z/
    small-3-workers/
      repeat-01/
        t...w1.json
        t...w2.json
        t...w3.json
        t...g.json
  round_robin_classic_20261124T172600Z/
    small-3-workers/
      repeat-01/
        t...w1.json
        t...w3.json
        t...lb.json
        t...g.json
```

A főmappa neve `<loadbalancer>_<mode>_<UTC timestamp>`, alatta a mérés típusa,
majd az ismétlés könyvtára található. Az alapértelmezett gyökér
`measurements/`; ezt a `DISTLB_MEASUREMENT_DIR` változóval lehet felülírni.
A futtató a `DISTLB_MEASUREMENT_RUN_DIR` változóval a JSON fájlokat
közvetlenül a megfelelő ismétléskönyvtárba íratja, és nem hoz létre egy újabb
időbélyeges almappát. Minden tesztfuttatás saját node-prefixet használ, így a
leállítás nem állítja le ugyanazon a gépen futó, ettől független BEAM node-okat.

Ha `-e`-t használsz, az kifejezés felel a forgalomgenerálásért, és ne add meg
mellette a `-r`, `-t` vagy `-d` opciókat. Az Elixir-kifejezésben használható
`Generator.set_request_generator/1` a Timer payloadjainak beállítására, majd
`Generator.generate_traffic_tps/2` a kívánt forgalmi szakasz futtatására.
Minden alábbi parancs 3.75 másodperces, 80%-os bemelegítéssel, 2 másodperc
lecsengési idővel, majd 15 másodperces mért fázissal indul.

Az alábbi parancsokat Bash shellben futtasd. A taskgenerátorok 1 ms-os
lépésekben adnak értéket, másodpercben. Minden parancs ugyanazt a rögzített
seedet használja, ezért az algoritmusok ugyanazt a taskidő-sorozatot kapják.

```bash
NORMAL_TASKS='Generator.set_request_generator(fn count -> :rand.seed(:exsss, {42, 43, 44}); for _ <- 1..count, do: (:rand.uniform(101) + 49) / 1000 end)'
VARIABLE_TASKS='Generator.set_request_generator(fn count -> :rand.seed(:exsss, {42, 43, 44}); for _ <- 1..count, do: (case :rand.uniform(10) do 1 -> 0.91; _ -> 0.01 end) end)'
```

Példa a `periodic_poll_push` distributed algoritmus `last_x_average`
mérőszámmal történő indítására:

```sh
./scripts/dist_lb_start.sh -w 3 -c 1,1,1 \
  -l periodic_poll_push -R last_x_average \
  -e "$NORMAL_TASKS; Generator.generate_traffic_tps(90, 24); Process.sleep(2000); Generator.generate_traffic_tps(405, 27) |> length() |> IO.inspect(label: \"measured requests\")"
```

Figyelj a distributed algoritmus pontos nevére: `periodic_poll_push` a
támogatott érték, nem `periodic_pull_push`.

### Alapszett parancsai — minden algoritmusra

Az `ALGORITHM` helyére rendre a vizsgált stratégiát írd. Az elméleti
kiinduló TPS-ek lent szerepelnek; a mérés előtt ezeket cseréld a
referencia-kapacitásból számított értékre, és ugyanazon topológia minden
algoritmusánál ugyanazt az értéket használd.

**A — 3 egyforma worker, 90%, 15 másodperc mérés:**

```sh
./scripts/dist_lb_start.sh -w 3 -c 1,1,1 -l ALGORITHM -e "$NORMAL_TASKS; Generator.generate_traffic_tps(90, 24); Process.sleep(2000); Generator.generate_traffic_tps(405, 27) |> length() |> IO.inspect(label: \"measured requests\")"
```

**B1 — vegyes kapacitás, 90%, 15 másodperc mérés:**

```sh
./scripts/dist_lb_start.sh -w 10 -c 1,1,1,1,1,1,2,2,3,3 -l ALGORITHM -e "$NORMAL_TASKS; Generator.generate_traffic_tps(480, 128); Process.sleep(2000); Generator.generate_traffic_tps(2160, 144) |> length() |> IO.inspect(label: \"measured requests\")"
```

**B2 — vegyes kapacitás, 100%, 15 másodperc mérés:**

```sh
./scripts/dist_lb_start.sh -w 10 -c 1,1,1,1,1,1,2,2,3,3 -l ALGORITHM -e "$NORMAL_TASKS; Generator.generate_traffic_tps(480, 128); Process.sleep(2000); Generator.generate_traffic_tps(2400, 160) |> length() |> IO.inspect(label: \"measured requests\")"
```

**B3 — vegyes kapacitás, 120%, 15 másodperc mérés:**

```sh
./scripts/dist_lb_start.sh -w 10 -c 1,1,1,1,1,1,2,2,3,3 -l ALGORITHM -e "$NORMAL_TASKS; Generator.generate_traffic_tps(480, 128); Process.sleep(2000); Generator.generate_traffic_tps(2880, 192) |> length() |> IO.inspect(label: \"measured requests\")"
```

### Algoritmus-összehasonlító bővítés parancsai

**C — 10 egyforma worker, 120%, 15 másodperc mérés:**

```sh
./scripts/dist_lb_start.sh -w 10 -c 1,1,1,1,1,1,1,1,1,1 -l ALGORITHM -e "$NORMAL_TASKS; Generator.generate_traffic_tps(300, 80); Process.sleep(2000); Generator.generate_traffic_tps(1800, 120) |> length() |> IO.inspect(label: \"measured requests\")"
```

**D — burstteszt, 10 egyforma worker: 5 s 90%, 1.25 s 200%, 7.5 s 90%:**

```sh
./scripts/dist_lb_start.sh -w 10 -c 1,1,1,1,1,1,1,1,1,1 -l ALGORITHM -e "$NORMAL_TASKS; Generator.generate_traffic_tps(300, 80); Process.sleep(2000); Generator.generate_traffic_tps(450, 90); Generator.generate_traffic_tps(250, 200); Generator.generate_traffic_tps(675, 90) |> length() |> IO.inspect(label: \"recovery requests\")"
```

**E — nagyobb kapacitáskülönbség, 120%, nagyon változó taskidő, 15 másodperc mérés:**

```sh
./scripts/dist_lb_start.sh -w 10 -c 1,1,1,1,1,1,4,4,6,6 -l ALGORITHM -e "$VARIABLE_TASKS; Generator.generate_traffic_tps(780, 208); Process.sleep(2000); Generator.generate_traffic_tps(4680, 312) |> length() |> IO.inspect(label: \"measured requests\")"
```

Az `-e` kifejezésben lévő `Generator.generate_traffic_tps/2` hívások a
megadott TPS-hez közelítőleg `kérésszám / TPS` ideig küldik a kéréseket.
A bemelegítési szakasz 3.75 másodperc, a 2 másodperces várakozás a mérés
előtti lecsengés. A burstteszt négy egymást követő szakaszból áll: bemelegítés,
5 másodperces alapforgalom, 1.25 másodperces burst, majd 7.5 másodperc
regenerálódás.

Ha a mért referencia-kapacitás eltér a táblázat elméleti értékétől, a
parancsban módosítsd a `Generator.generate_traffic_tps/2` hívások TPS-ét, a
kérésszámokat pedig számítsd újra a rövidített fázisokra. Például 150 TPS-es
vegyes klaszterkapacitásnál a B1–B3 mérési TPS-ek 135, 150 és 180; a
bemelegítés 120 TPS. A 15 másodperces mérés darabszáma `TPS × 15`, a
3.75 másodperces bemelegítésé `TPS × 3.75`.

## Mérés és kiértékelés

Minden futásról rögzítsd:

- sikeresen befejezett kérések száma és tényleges áteresztőképesség;
- p50, p95 és p99 válaszidő;
- workerenként végrehajtott kérések és kihasználtság;
- a várakozósor mérete, ha elérhető;
- hibák, eldobott kérések és timeoutok;
- a bursttesztnél a sor kiürüléséhez szükséges idő.

A 120%-os terhelésnél ne csak a válaszidőt nézd: jegyezd fel, hogy nő-e
folyamatosan a sor, illetve a terhelés megszűnése után helyreáll-e a rendszer.
Azonos terhelés és taskidő-sorozat mellett az algoritmusok három ismétlésének
mediánját hasonlítsd össze.

## Megvalósítás előtt ellenőrizendő korlátok

Az indítóscript `-c` kapcsolója workerenként `max_load` értéket ad át a
`start.sh`-nek; értékei pozitív egész számok, és pontosan annyinak kell lenniük,
ahány workert a `-w` megad. Az `-e` kapcsoló a generator node-on futó Elixir
kifejezés, a workerek regisztrálása után. A `Generator` hosszú terhelési
szakaszokra végtelen GenServer-hívási timeoutot használ, és minden hívásnál
egyedi kérésazonosítókat rendel hozzá, így több egymást követő fázis sem írja
felül a korábbi fázis kéréseit.