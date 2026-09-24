# Szakdolgozati Témaspecifikáció: Elosztott Intelligens Load Balancer és Klaszter Menedzser (Decentralizált Architektúra)

## 1. A téma összefoglalása és kontextusa

A BME SZIT (Számítástudományi és Információelméleti Tanszék) mérnöki elvárásaival összhangban a projekt a nagy rendelkezésre állású, skálázható elosztott rendszerek tervezésének módszertanát vizsgálja. A kutatás központi eleme a paradigmaváltás: az önálló laboratóriumi munka során alkalmazott C++ alapú, megosztott memóriás párhuzamosságtól való elmozdulás az Elixir/OTP alapú Actor-modell irányába. Míg a C++ implementációk során a teljesítményt elsősorban hardverközeli korlátok – mint a gyorsítótár-koherencia protokollok (MESI), a hamis megosztás (false sharing) és a `#pragma omp critical` által okozott szál-szinkronizációs overhead – limitálták, addig az Actor-modellnél a szűk keresztmetszet a hálózati késleltetésre és a szerializációs költségekre (serialization overhead) tevődik át.

A kutatás elméleti hátterét a korábban vizsgált párhuzamos algoritmusok (MST, rendezések) elosztott környezetbe való adaptálása adja. A cél a hardveres CAS (Compare-and-Swap) műveletek és rögzített memóriacímek világából ellépve egy olyan BEAM VM alapú rendszer létrehozása, amely aszinkron üzenetküldéssel küszöböli ki a megosztott állapotból fakadó versenyhelyzeteket.

**Főbb célkitűzések:**

- Egy decentralizált, „single point of failure” (SPOF) nélküli klaszter-architektúra tervezése.
- Konzisztens hashelésen alapuló dinamikus terheléselosztó implementálása.
- Decentralizált állapotfigyelés és hibatűrés megvalósítása Gossip protokoll segítségével.
- Hálózati szintű „work-stealing” mechanizmus kidolgozása az aszimmetrikus terhelés kezelésére.

Ezen célok megvalósításához elengedhetetlen a hálózati topológia és a rajta futó algoritmusok matematikai és mérnöki precizitású összehangolása.

## 2. Decentralizált Architektúra és Hálózati Algoritmusok

A modern felhőalapú architektúrákban a Master node hiánya stratégiai előnyt jelent, mivel megszünteti a hierarchikus szűk keresztmetszeteket. A projektben javasolt Peer-to-Peer topológia az alábbi algoritmusokra épül:

- **Consistent Hashing:** A csomópontok egy logikai gyűrűt alkotnak. Az algoritmus biztosítja a „sticky sessions” funkciót, ahol a kliens kérései konzisztensen ugyanahhoz a node-hoz rendelődnek. A gyűrű dinamikus: node-kiesés esetén csak a kulcsok O(1/n) része igényel újrakiosztást.
- **Gossip Protokoll:** A klaszter állapotának (terheltség, elérhetőség) terjesztése aszinkron módon történik. Ez biztosítja a klaszter-szintű tudatosságot központi registry nélkül is, minimalizálva a hálózati forgalmat.
- **Hálózati Work-Stealing:** Az Intel TBB-ből ismert munkalopás elosztott verziója. A tétlen node-ok proaktívan kérdeznek le feladatokat a túlterheltektől. A rendszernek védelmet kell nyújtania a „pattogó kérések” (bouncing requests) ellen, megelőzve a végtelen üzenethurkokat.

### Interfész architektúra

A rendszer modularitását az algoritmikus és a routing réteg szétválasztása biztosítja:

|   |   |   |   |
|---|---|---|---|
|Interfész típusa|Feladata|Példa stratégiák|Kényszerfeltétel (Constraint)|
|**Task Interface**|Feladatdefiníció és végrehajtás.|Distributed MST, Sort.|Szerializálható be- és kimenet.|
|**Load Balancer**|Kiosztási logika.|Consistent Hashing, Weighted.|Állapotmentes (Stateless) működés.|

Az elméleti architektúra robusztusságát a hibatűrő mechanizmusok és a kritikus állapotok kezelése teszi teljessé.

## 3. Hibatűrés és Kritikus Állapotkezelés

Az elosztott rendszerek tervezésekor a CAP tétel értelmében egyensúlyt kell találni a konzisztencia és a rendelkezésre állás között. A projekt a partíciótűrést tekinti alapvetőnek (AP rendszer).

- **Result Routing és Failover:** A rendszer támogatja a közvetlen (direct) és közvetett (proxy) válaszküldést. Node-kiesés esetén a „Re-convergence Time” (újrakonvergálási idő) kritikus metrika: a Gossip protokollnak és a hashelési gyűrűnek másodperceken belül frissítenie kell az útvonalválasztási táblákat.
- **Split-brain kezelés:** Hálózati szétesés (netsplit) esetén a rendszer egyszerűsített konszenzusos stratégiát (vagy kvórum-alapú döntéshozatalt) alkalmaz a klaszter integritásának megőrzésére.
- **Backpressure:** Az Elixir folyamatok postaládájának (mailbox) túlcsordulása elleni védelem. A rendszernek aktívan jeleznie kell a túlterheltséget a küldő felé (load shedding), megakadályozva a BEAM VM memória-kimerülését.

## 4. Bővítési Opciók és Technológiai Integráció

A rendszer keretrendszerként funkcionál, amelybe komplex gráfalgoritmusok integrálhatók.

- **Algoritmikus integráció:** Az MST algoritmusok közül a **Borůvka-algoritmus** mellett implementálásra kerül annak elosztott megfelelője, a **GHS-algoritmus** (Gallager, Humblet, and Spira). A rendszer külön stratégiát alkalmaz ritka és sűrű gráfokra: sűrű gráfoknál a mátrix-alapú redukciót, míg ritka gráfoknál a prioritási sorral támogatott aszinkron élvizsgálatot preferálja.
- **Hibrid stratégia:** Kis részgráfok esetén a rendszer „Serial Fallback” mechanizmust alkalmaz, ahol az elosztott overhead elkerülése érdekében egyetlen node-on, szekvenciálisan futtatja le a számítást (pl. O(E \log V) komplexitással).
- **Implementáció:** Mérlegelésre kerül a **Riak Core** keretrendszer használata, amely robusztus megoldást kínál a vnode-alapú elosztásra és a konzisztens hashelésre. A monitorozást egy **Phoenix LiveView** alapú valós idejű dashboard segíti.

## 5. Mérések, Kiértékelés és Validáció

A mérések célja a mérnöki döntések validálása, az önálló laborban finomított metodológia alapján.

**Kulcsmetrikák (The "So What?" Layer):**

- **Efficiency Metric (E):** E = \frac{Wall\_Time_{serial}}{Wall\_Time_{dist} \times Nodes}. Azt vizsgáljuk, hogy a párhuzamosítás mennyire közelíti meg a lineáris skálázódást.
- **Wall Time vs. CPU Time:** Ha CPU\_Time \gg Wall\_Time, az elosztott overhead vagy szerializációs szűk keresztmetszet jelenlétére utal. Ez segít azonosítani a hálózati kommunikáció és a tényleges számítás arányát.
- **Re-convergence Time:** A node-kiesés és az állapottér konzisztenssé válása között eltelt idő.
- **Latency vs. Throughput:** Azonosítjuk a rendszert korlátozó tényezőket (network-bound vs. CPU-bound).

A terhelésgeneráláshoz a **k6** és **Locust** eszközöket használjuk, szimulálva a nagy számú, egyidejű kliens-kapcsolatot.

## 6. Ütemterv és Mérföldkövek

Az ütemterv a BME BSc szakdolgozati követelményrendszeréhez igazodva, 14 hetes bontásban határozza meg a haladást:

1. **1-2. hét (Irodalomkutatás):** Elixir/OTP elmélyülés, elosztott algoritmusok (GHS, Paxos) tanulmányozása.
2. **3-5. hét (Core Architektúra):** Decentralizált klaszter-logika, Gossip protokoll és Consistent Hashing prototípus fejlesztése.
3. **6-9. hét (Algoritmus integráció):** Elosztott MST (GHS) és rendező algoritmusok beépítése; work-stealing és bouncing request védelem implementálása.
4. **10-12. hét (Mérések és Validáció):** Benchmarking k6 segítségével, hatékonysági metrikák számítása, hálózati overhead elemzése.
5. **13-14. hét (Dokumentáció):** Szakdolgozat véglegesítése, eredmények szintézise.

**Záró konklúzió:** A specifikációban vázolt rendszer a szoftverarchitektúra modern irányvonalait ötvözi a klasszikus elosztott algoritmusokkal. A projekt eredménye egy tudományosan megalapozott, nagy rendelkezésre állású keretrendszer, amely méltó lezárása a tanszéken végzett mérnök informatikus hallgatói munkának.