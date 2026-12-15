#set document(title: "Edgebreaker: implementace a experimenty", author: "Vojtěch Vokolovič")
#set page(paper: "a4", margin: 2.5cm, numbering: "1")
#set par(justify: true)
#set heading(numbering: "1.")
#set text(lang: "cs")

#align(center)[
  #text(size: 18pt, weight: "bold")[Edgebreaker: implementace a experimenty] \
  #v(4pt)
  #text(size: 11pt)[Vojtěch Vokolovič, KIV/ZPOS + KIV/APG, ZS 2026] \
  #text(size: 10pt)[Repozitář: implementace v jazyce Odin]
]

= Úvod

Tato práce popisuje implementaci kompresního algoritmu Edgebreaker pro trojúhelníkové plošné sítě (meshe) a navazující experimenty porovnávající tuto implementaci s referenční knihovnou Draco. Cílem bylo naprogramovat kompresi i dekompresi formátu založeného na Edgebreakeru, navrhnout vlastní binární kontejner `.ebk`, otestovat korektnost round-tripu na velké sadě meshů a změřit kompresní poměr a čas.

Struktura dokumentu odpovídá této cestě. Nejprve je popsán původní Edgebreaker a princip kódování konektivity CLERS. Následuje popis dekodéru Wrap \& Zip, který byl implementován jako první a slouží jako referenční jednoduchý dekodér. Poté je popsán dekodér Spirale Reversi. Další kapitola dokumentuje konkrétní implementaci v jazyce Odin, včetně odchylek od původních návrhů. Závěr věnují kapitoly experimentálnímu nastavení, výsledkům a shrnutí.

Implementace je rozdělena do balíčků: `src/corner_table` (reprezentace meshe a načítání/ukládání OBJ), `src/mesh_diagnose` (validace meshe), `src/obj` (konverze formátů), `src/ebk` (komprese, dekomprese, binární/textový formát, trace), `src/ebk_vis` (vizualizace průběhu z trace) a `src/ebk/test_all_meshes` (hromadné testování a analýza logů).

= Popis původního algoritmu Edgebreaker (encode)

Edgebreaker popsal Jarek Rossignac jako metodu komprese konektivity trojúhelníkových meshů. Algoritmus prochází mesh po trojúhelnících a buduje spanning tree vrcholů; pro každý navštívený trojúhelník zapíše jeden symbol z abecedy CLERS. Výstupem komprese konektivity je tedy řetězec symbolů délky rovné počtu trojúhelníků (v základní variantě jeden symbol na trojúhelník) plus data potřebná pro rekonstrukci geometrií a případné díry/úchyty.

Vstupem je orientovatelná trojúhelníková mesh reprezentovaná jako corner table. Corner table ukládá pro každý corner `c` vrchol `c2v[c]`, opačný corner `op[c]` a jeden incidentní corner vrcholu `v2c[v]`. Operace `next(c)` a `prev(c)` se počítají z indexu corneru v trojúhelníku, `left(c)` a `right(c)` využívají tabulku opačných cornerů. Tato reprezentace umožňuje lokální průchod meshí v konstantním čase na operaci.

Algoritmus udržuje aktuální hranici (gate) mezi již zpracovanou a nezpracovanou částí meshe. V této implementaci je gate reprezentován přímo cornerem cílového trojúhelníku: `next(gate)` je počáteční vrchol brány (`gs`) a `prev(gate)` koncový vrchol brány (`ge`). Podle toho, zda je vrchol proti bráně nový a zda jsou pravý/levý sousední trojúhelník již navštíveny, encoder vybere jeden z pěti symbolů:

- `C` (create): tip vrchol trojúhelníku ještě nebyl navštíven. Vrchol je emitován do seznamu vrcholů a průchod pokračuje pravým sousedem přes aktuální bránu.
- `R` (right): tip není nový, pravý soused byl navštíven, levý ne. Průchod jde doleva.
- `L` (left): tip není nový, levý soused byl navštíven, pravý ne. Průchod jde doprava.
- `S` (split): tip není nový a oba sousedé jsou nenavštívení. Aktuální hranice se rozdělí na dvě smyčky; levá větev se odloží na zásobník a průchod pokračuje pravou větví.
- `E` (end): tip není nový a oba sousedé jsou již navštívení. Aktuální smyčka končí; další brána se bere ze zásobníku.

Před samotným CLERS průchodem probíhá značení hranic (`MARKING`). Všechny vrcholy ležící na hranici meshe jsou označeny, aby nebyly chybně klasifikovány jako nové vrcholy při průchodu vnitřku. Následuje konektivní průchod (`CONNECTIVITY`), který produkuje symboly, pořadí vrcholů, topologické záznamy a metadata komponent. Geometrie vrcholů je v této implementaci ukládána jako kvantizované hodnoty (absolutní nebo predikované reziduály); jejich interpretace je popsána v kapitole implementace.

Pro meshe s více komponentami encoder opakuje výběr další nenavštívené komponenty. Pro komponentu s hranicí se startuje na hraničním vrcholu a hranice se nejprve projde a emituje v pořadí smyčky. Pro uzavřenou komponentu se emitují dva počáteční vrcholy brány a třetí vrchol přijde prvním symbolem `C` nebo při splitu.

Při kompresi se také evidují topologické situace odpovídající dírám a ušitým spojům (`S` s napojením na existující hranici). Pro každý takový záznam se ukládá krok symbolu `S`, krok návratu (`arrival_step`), strana návratu a délka díry. Tato metadata jsou součástí kódovaného meshe.

#import "CLERS.typ": C as C_case, L as L_case, R as R_case, S as S_case, E as E_case

#figure(
  grid(
    columns: 3,
    gutter: 8pt,
    C_case, L_case, R_case,
    S_case, E_case,
  ),
  caption: [Základní CLERS operace (převzato z prezentačních obrázků v `~/school/apg/sem/CLERS.typ`).],
)

= Popis původního Wrap \& Zip

Wrap \& Zip je dekódovací schéma navržené pro Edgebreaker tak, aby bylo jednoduché na implementaci a intuitivní. Rossignac a Szymczak jej popsali jako doplněk k Edgebreaker kompresi: konektivita se rekonstruuje během jednoho průchodu CLERS řetězcem zleva doprava, zatímco geometrie vrcholů může být přiřazena až po rekonstrukci konektivity.

Název odpovídá dvěma operacím. "Wrap" znamená vytvoření nového trojúhelníku přilepeného k aktivní bráně: při čtení symbolu se podle něho přidá trojúhelník a aktualizuje se aktivní hranice. "Zip" znamená slepení dvou hran hranice, které spolu mají sdílet hranu, ale v okamžiku vytvoření ještě nebyly spojeny. Zip se typicky vyvolá při zpracování symbolů, které uzavírají lokální smyčku, a při napojování hranic po splitu.

Při vysvětlování Wrap \& Zip se často používá značení šipečkami na hranicích: aktivní brána určuje směr průchodu, symboly `C/L/R/S/E` určují, kam se hranice "obalí" a které hrany se mají později "zipnout". Zejména symbol `S` vytváří dvě pokračování (větev se odloží), což odpovídá rozdělení hranice na dvě smyčky; u symbolu `E` se naopak smyčka uzavírá.

V implementovaném Wrap \& Zip se konektivita dekóduje v jednom dopředném průchodu přes symboly. Decoder udržuje zásobník bran, aktuální volný vrcholový index a mapy vzniklé z topologických záznamů. Pro symboly platí:

- `C`: vytvoří se nový trojúhelník, jeho tip dostane nový vrchol, pravá hrana se napojí na další bránu.
- `R`: nový trojúhelník se napojí doleva, brána pokračuje levým okrajem.
- `L`: nový trojúhelník se napojí doprava, brána pokračuje pravým okrajem.
- `S`: trojúhelník rozdělí průchod; levá hrana je buď volná pro pozdější spojení, nebo se ihned napojí podle topologického záznamu (handle/hole glue). Levá pokračovací brána se odloží na zásobník.
- `E`: ukončí aktuální smyčku a vrátí bránu ze zásobníku.

Po průchodu komponenty se provede dozipování zbývajících volných hran (`finish_zips`) a kontrola hranice komponenty. Následně proběhne druhý průchod pro geometrii: stejná CLERS rozhodnutí se přehrávají nad již známou konektivitou a vrcholům se přiřazují kvantizované pozice nebo dekódované reziduály. Toto rozdělení na konektivitu a geometrii zjednodušuje návaznost na formát souboru, kde jsou vrcholy uloženy v pořadí odpovídajícím kompresi.

Původní článek: J. Rossignac, A. Szymczak, "Wrap\&Zip decompression of the connectivity of triangle meshes compressed with Edgebreaker", Computational Geometry, 1999. Základní Edgebreaker: J. Rossignac, "Edgebreaker: Connectivity compression for triangle meshes", IEEE TVCG, 1999.

= Popis původního Spirale Reversi

Spirale Reversi je alternativní dekodér pro Edgebreaker, který čte CLERS řetězec v opačném pořadí. Jeho motivací je odstranit potřebu zip operací: trojúhelníky se přidávají tak, aby se napojovaly na již známou strukturu, nikoli na budoucí volné hrany. Dekódování konektivity je proto organizačně jiné než u Wrap \& Zip.

Při reverzním průchodu má decoder k dispozici informaci o trojúhelníku, který byl v původním průchodu následníkem. To umožňuje konstruovat konektivitu bez explicitního zipování. V této implementaci jsou topologická spojení (handle/hole) před průchodem převedena na mapu `handle_s` a odpovídající hrany jsou slepeny předem (`glue_topology`). Během zpětného průchodu se pak interpretují symboly opačně:

- `C`: pravá hrana se napojí na následníka; levý okraj se uzavře do hvězdice kolem tip vrcholu.
- `L`: pravá hrana se napojí na následníka; levá byla vyřešena dříve.
- `R`: levá hrana se napojí na následníka; pravá byla vyřešena dříve.
- `S`: pravá hrana se napojí na následníka; levá hrana se buď řeší topologickým glue, nebo se napojí na bránu uloženou na zásobníku.
- `E`: neprovádí napojení na následníka (komponenta končí), ale odloží následníka jako bránu pro odpovídající split.

Po rekonstrukci konektivity se vrcholům přiřadí identifikátory (`label_component_vertices`) a dopočítá se tabulka `v2c`. Geometrie se pak dekóduje dopředným průchodem přes komponenty ve stejném pořadí, v jakém byly vrcholy emitovány při kompresi. Tento dopředný geometrický průchod je implementačně sdílený s Wrap \& Zip.

Nevýhodou Spirale Reversi je práce s obráceným pořádkem symbolů a nutnost mít k dispozici metadata potřebná pro správné určení hranic komponent a topologických spojů. V této implementaci se navíc nevyhýbá druhému průchodu: konektivita se staví reverzně, ale geometrie se přiřazuje dopředně. Tím je zachována kompatibilita s uloženým pořádkým vrcholů a s predikčním kódováním.

Původní článek: M. Isenburg, J. Snoeyink, "Spirale Reversi: Reverse decoding of the Edgebreaker encoding", Computational Geometry, 2001.

= Popis implementace

== Jazyk a struktura projektu

Implementace je v jazyce Odin. Reprezentace meshe je corner table (`src/corner_table`), která načítá a ukládá OBJ soubory. Balíček `src/ebk` obsahuje encoder, dva dekodéry, společnou geometrickou fázi, vertex kodeky, kvantizaci, aritmetické kódování symbolů, čtení/zápis souborů a volitelný trace. CLI (`src/ebk/cmd`) umí komprimovat OBJ do `.ebk` a dekomprimovat `.ebk` zpět do OBJ. Vizualizér (`src/ebk_vis` a `src/ebk_vis/cmd`) přehrává trace události.

Kompresní rozhraní je procedura `compress`, která přijímá corner table, druh vertex kodeku, volitelný listener trace a alokátor. Výstupem je `Encoded_Mesh` obsahující kvantizaci, CLERS symboly, vrcholová data (pozice nebo reziduály), topologii a metadata komponent. Dekompresní rozhraní `decompress` přijímá `Encoded_Mesh`, cílovou corner table, druh dekodéru a listener.

== Formát `.ebk`

Binární formát je definován v `src/ebk/binary_format.odin` a zapisován/čten ve verzi `BINARY_VERSION = 3`. Soubor obsahuje magic `EDGB`, verzi, typ vertex kodeku, velikost souřadnice, parametry kvantizace (počet bitů, origin, step), počet symbolů a aritmeticky zakódované CLERS symboly, topologické záznamy, metadata komponent a vertex data jako zigzag kódované integer hodnoty.

Kvantizace převádí souřadnice do celočíselné mřížky v rozsahu daném počtem bitů (`QUANT_BITS_DEFAULT = 16`, maximum 20). Při kompresi se vstupní pozice kvantizují a do `Encoded_Mesh` se ukládají kvantizované hodnoty. Při dekompresi se po rekonstrukci aplikuje `dequantize`. Tím je round-trip definován vůči kvantizované referenci, ne vůči původním float hodnotám OBJ.

CLERS symboly jsou v binárním formátu kódovány order-0 adaptivním aritmetickým kodérem nad pevnou abecedou pěti symbolů (`C, S, R, L, E`). Model začíná uniformně (četnost 1 pro každý symbol) a po každém symbolu se aktualizuje; model se do souboru neukládá. Dekodér zná počet symbolů z kontejneru, proto není potřeba EOF symbol. Četnosti se při dosažení limitu škálují, aby čitatel zůstal omezený.

Vedle binárního formátu existuje i jednoduchý textový formát `.simple.ebk` určený pro ladění.

== Vertex kodeky

Implementace podporuje dva vertex kodeky:

- `RAW`: ukládá kvantizovanou pozici vrcholu přímo.
- `DELTA_PARALLELOGRAM`: pro hranici používá delta kódování vůči předchozímu vrcholu ve smyčce, pro vnitřní tip vrchol používá paralelogramovou predikci.

Paralelogramová predikce používá kontext brány a protějšího vrcholu: predikovaný vrchol je `gs + ge - op`. Do souboru se ukládá reziduum `prediction - position`; dekodér vrací `prediction - residual`. Delta kódování ukládá `pos - prev` a dekóduje `prev + residual`. Při geometrii se proto používá stejný průchodový kontext jako při kompresi, včetně pořadí zpracování komponent a startovních vrcholů.

== Odchylky a známé nedodělky

- Spirale Reversi používá druhý dopředný geometrický průchod (`decode_geometry`) stejně jako Wrap \& Zip. Původní motivace Spirale Reversi je reverzní rekonstrukce konektivity; geometrie je zde oddělena kvůli jednotnému ukládání vertex dat a predikci.
- Hranice nejsou reprezentovány explicitním half-edge linked listem. Encoder označuje hraniční vrcholy pomocí značek; tato varianta byla zvolena po dřívějším pokusu s explicitní hranicí (viz poznámka v `doc/tmp.typ`, dead end č. 2).
- Komprese používá kvantizaci na celočíselnou mřížku. To je záměrná ztrátová reprezentace geometrie (při zachování topologie podle CLERS průchodu) a round-trip se porovnává vůči kvantizované referenci.
- Před kompresí se mesh diagnostikuje (`mesh_diagnose.check_mesh`). Nevalidní meshe jsou odmítnuty; testovací harness proto hlásí zvlášť validní a nevalidní vstupy.
- Dekodér Wrap \& Zip obsahuje historicky citlivou část se zipováním po glue (`finish_zips` / `zip`). Chyba v této oblasti byla v projektu již opravena (viz dead end č. 3 v `doc/tmp.typ`).
- V encoderu je ponechán TODO komentář u výběru další komponenty (`case 2 & 3 looks unreachable???`); jde o známou technickou poznámku, nikoli o potvrzený aktivní bug.
- Trace je podmíněný kompilací (`-define:TRACE=true`). V běžném buildu se trace volání nevkládají.
- Paměťová náročnost nebyla v experimentech systematicky měřena. Srovnání času s Dracem je omezené tím, jak jsou jednotlivé nástroje spouštěny (viz kapitola Pokusy).

= Popis pokusů

== Testovací stroj a prostředí

Experimenty byly spouštěny lokálně na jednom starším consumer notebooku. Konfigurace stroje:

- CPU: Intel i5-1035G1 (4 jádra / 8 vláken)
- RAM: 8 GB
- OS: CachyOS Linux

Nastavení porovnávaných nástrojů:

- EBK: build `-o:speed`, 16bitová kvantizace, spuštění jako externí proces.
- Draco 1.5.9: `-cl 10 -qp 16`, build `Release`, spuštění jako externí proces.
- Oba nástroje byly měřeny stejným způsobem jako CLI procesy (včetně startu procesu a souborového I/O), aby byly podmínky srovnatelné.

Log testovacího harnessu navíc ukládá časové razítko, git commit, verzi Odinu, režim buildu a cesty k nástrojům. Výsledky uvedené níže pocházejí z běhu zaznamenaného jako `run_1797262231.jsonl` (soubor není ve verzování) a shrnutého v `src/ebk/test_all_meshes/superlog70`. Podle `doc/tmp.typ` trval jeden z delších běhů 5 h 38 m 35 s v režimu `-o:speed` (Draco v release režimu); tento údaj je orientační.

== Dataset

Dataset byl sestaven z OBJ/STL/X3D zdrojů ve stromu `assets/` (skript pro stahování v `assets/fetched/`). Před testem se soubory konvertovaly do OBJ (`convert_everything_to_obj`). Testovací harness pak procházel všechny `.obj` soubory pod `ASSETS_REL`.

V analyzovaném běhu (`superlog70`) bylo nalezeno 46 248 OBJ souborů, 0 přeskočeno, 46 248 načteno. Diagnóza označila 25 063 meshů jako validní (54,2 %) a 21 185 jako nevalidní (45,8 %). Nevalidní meshe nebyly komprimovány. Důvody nevalidity zahrnují například neorientovatelné hrany, ne-manifold hrany/vrcholy, degenerované nebo duplicitní trojúhelníky, nereferencované vrcholy a ne-konečné vrcholy.

== Co se měřilo

Harness `src/ebk/test_all_meshes` spouští každý testovaný OBJ soubor v samostatném worker procesu. Pro každý soubor ukládá JSONL záznamy o načtení, diagnostice, kompresi, uložení souboru, dekompresi, rovnosti a ukončení workeru.

Měřené veličiny:

- čas komprese a dekomprese EBK (nanosekundy, in-process volání knihovny);
- velikost vstupního OBJ a výstupního `.ebk` souboru;
- úspěch komprese/dekomprese;
- rovnost dekódovaného meshe s originálem (`mesh_diff`), interpretovaná vůči kvantizované referenci;
- diagnostika vstupního meshe (počty vrcholů/trojúhelníků/hran, komponenty, hranice, vady).

Pro kompresi byly testovány oba vertex kodeky: `RAW` a `DELTA_PARALLELOGRAM`. Pro dekompresi byly testovány oba dekodéry: `WRAP_AND_ZIP` a `SPIRALE_REVERSI`. Pro validní mesh tedy vznikají čtyři kombinace codec/dekoder.

== Srovnání s Draco

Jako externí reference se používá Draco (`draco_encoder-1.5.9`, `draco_decoder-1.5.9`). Draco se spouští jako proces s argumenty:

- encoder: `-cl 10 -qp 16 -i <input.obj> -o <out.drc>`
- decoder: `-i <input.drc> -o <out.obj>` (bez dodatečných argumentů)

Měření času Draca zahrnuje start procesu a práci nástroje se soubory. EBK časy v hlavní tabulce jsou in-process časy knihovny. Harness proto navíc podporuje i externí spuštění EBK binárky (`EBK_EXTERNAL_*`), aby bylo možné porovnat časy při stejné procesní hranici. Do externí EBK binárky se předávají argumenty `-codec:<...>` a `-decoder:<...>`.

== Poznámka k interpretaci času

Porovnání EBK vs. Draco není zcela symetrické: EBK měření v části "compression/decompression" je in-process, Draco je procesní. Část "EXTERNAL EBK vs DRACO" a "IN-PROCESS vs EXTERNAL EBK" tento rozdíl částečně kompenzuje. I tak je potřeba interpretovat čas opatrně, zejména u malých meshů, kde dominuje režie procesu a I/O.

= Výsledky

== Souhrn korektnosti

V běhu `superlog70` bylo testováno 46 248 načtených OBJ souborů. Validních meshů bylo 25 063, nevalidních 21 185. Všechny validní meshe byly úspěšně zkomprimovány oběma kodeky (50 126 kompresních pokusů celkem, 0 selhání). Dekomprese proběhla ve všech 100 252 pokusech bez hlášené chyby a bez worker crashů.

Kontrola rovnosti (`decoded mesh vs original`) prošla ve 100 204 případech a v 48 případech nahlásila rozdíl (0,05 %). Podle souhrnu v logu se rozdíly objevily stejně u obou dekodérů pro daný kodek, což ukazuje na rozdíl vzniklý před dekódováním (kvantizace/kódování geometrie), nikoli na rozdíl mezi Wrap \& Zip a Spirale Reversi. V `doc/tmp.typ` je tato skupina popsána jako 12 problematických meshů souvisejících s kvantizací (degenerované trojúhelníky po kvantizaci), konkrétní příklad `thingi10k/thingi_62587_g1.obj`.

== Kompresní poměr a rychlost EBK

Tabulka níže shrnuje in-process výsledky EBK podle vertex kodeku. Poměr je `encoded / source`, tedy menší hodnota znamená menší výstup.

#table(
  columns: (auto, auto, auto, auto, auto),
  inset: 5pt,
  stroke: 0.5pt,
  [*Codec*], [*N kompresí*], [*Prům. čas komprese*], [*Prům. poměr*], [*Celkový poměr*],
  [RAW], [25 063], [--], [18,109 %], [11,127 %],
  [DELTA\_PARALLELOGRAM], [25 063], [--], [12,657 %], [5,310 %],
  [vše], [50 126], [20 985,22 us], [15,383 %], [8,219 %],
)

Dekomprese podle dekodéru:

#table(
  columns: (auto, auto, auto),
  inset: 5pt,
  stroke: 0.5pt,
  [*Dekodér*], [*N dekompresí*], [*Prům. čas*],
  [WRAP\_AND\_ZIP], [50 126], [2 974,70 us],
  [SPIRALE\_REVERSI], [50 126], [2 997,78 us],
  [vše], [100 252], [2 986,24 us],
)

DELTA\_PARALLELOGRAM dosáhl výrazně lepšího kompresního poměru než RAW. Oba dekodéry měly velmi podobný průměrný čas dekomprese; rozdíl je v tomto souhrnu malý.

== Srovnání s Draco podle velikosti vstupu

Následující tabulka používá data z části "DRACO COMPARISON" (`superlog70`). Časy EBK jsou in-process, časy Draca zahrnují proces a I/O. Poměr je opět `encoded / source`.

#table(
  columns: (auto, auto, auto, auto, auto, auto),
  inset: 4pt,
  stroke: 0.5pt,
  [*Skupina OBJ*], [*Codec*], [*EBK avg*], [*Draco avg*], [*Draco/EBK size*], [*EBK menší*],
  [< 1 KiB], [RAW], [34,979 %], [23,309 %], [0,651x], [6,2 %],
  [< 1 KiB], [DELTA], [32,251 %], [23,309 %], [0,709x], [7,5 %],
  [< 10 KiB], [RAW], [20,156 %], [7,858 %], [0,360x], [0,7 %],
  [< 10 KiB], [DELTA], [15,540 %], [7,858 %], [0,476x], [4,7 %],
  [< 100 KiB], [RAW], [17,837 %], [4,823 %], [0,267x], [0,0 %],
  [< 100 KiB], [DELTA], [12,199 %], [4,823 %], [0,396x], [0,1 %],
  [< 1 MiB], [RAW], [14,057 %], [4,277 %], [0,317x], [0,0 %],
  [< 1 MiB], [DELTA], [7,694 %], [4,277 %], [0,590x], [0,0 %],
  [< 10 MiB], [RAW], [11,131 %], [3,598 %], [0,302x], [0,0 %],
  [< 10 MiB], [DELTA], [5,703 %], [3,598 %], [0,610x], [0,7 %],
  [>= 10 MiB], [RAW], [10,189 %], [2,481 %], [0,228x], [0,0 %],
  [>= 10 MiB], [DELTA], [4,460 %], [2,481 %], [0,545x], [0,5 %],
)

Výsledky ukazují, že Draco dosahuje lepšího kompresního poměru ve většině případů. EBK je občas menší na velmi malých vstupech, ale podíl takových případů je malý. Zároveň je vidět, že DELTA\_PARALLELOGRAM se s rostoucí velikostí meshe zlepšuje a u velkých meshů se přibližuje Dracu více než RAW (např. `>= 10 MiB`: DELTA 4,460 % vs. Draco 2,481 %, RAW 10,189 %).

U času je nutná opatrnost. In-process EBK komprese je v logu často rychlejší než procesní Draco, ale externí EBK (`EXTERNAL EBK vs DRACO`) je výrazně pomalejší než in-process varianta právě kvůli režii procesu a I/O. Z logu `IN-PROCESS vs EXTERNAL EBK` vyplývá, že externí varianta produkuje stejné velikosti souborů (same size 100 %), ale má řádově vyšší čas.

== Rovnost a rozdíly

Rozdíly po round-tripu byly vzácné (48 z 100 252). Všechny byly konzistentní napříč dekodéry, což podporuje hypotézu problému v kvantizaci/geometrii před dekódováním. Harness navíc ukládá první odlišnou vlastnost (`Mesh_Difference`) a vzorky problémových meshů; pro detailní diagnostiku je potřeba analyzovat konkrétní log a reprodukovat vybrané případy.

= Shrnutí

Byla vytvořena implementace Edgebreaker komprese a dekomprese trojúhelníkových meshů v jazyce Odin. Implementace podporuje corner-table reprezentaci, CLERS kompresi, dva dekodéry (Wrap \& Zip a Spirale Reversi), dva vertex kodeky (RAW a DELTA\_PARALLELOGRAM), kvantizaci, binární kontejner `.ebk` s aritmetickým kódováním symbolů a volitelný trace pro vizualizaci.

Při implementaci došlo k několika odchylkám od původních návrhů: geometrie je dekódována dopředným průchodem i u Spirale Reversi, hranice se řeší značkami místo explicitní half-edge struktury a geometrie je kvantizována na celočíselnou mřížku. Součástí práce je také testovací harness, který umí hromadně zpracovat dataset, porovnat výsledek s Dracem a vytvořit JSONL log pro následnou analýzu.

Experiment na 46 248 OBJ souborech (25 063 validních meshů) ukázal, že implementace je funkční na široké sadě dat: komprese i dekomprese proběhly bez pádů a bez hlášených chyb dekomprese, s 0,05 % rozdílů v geometrické rovnosti po round-tripu. DELTA\_PARALLELOGRAM výrazně zlepšil kompresní poměr oproti RAW.

= Závěr

Výsledky ukazují, že vlastní implementace Edgebreakeru zvládne prakticky zpracovat velký dataset trojúhelníkových meshů a že pro velké meshe je kompresní poměr s predikcí DELTA\_PARALLELOGRAM rozumný. Draco přesto zůstává v kompresním poměru výrazně lepší. To je očekávatelné: Draco je optimalizovaný produkční kodek s vlastním bitstreamem a predikcemi, zatímco tato práce implementuje Edgebreaker jako srozumitelný experimentální kodek nad jednoduchým kontejnere.

Srovnání času je třeba číst s rezervou. In-process EBK měření neobsahuje stejnou režii jako procesní volání Draca; externí srovnání ukazuje, že režie procesu a I/O je u malé binárky podstatná. Paměťová náročnost nebyla měřena, a je pravděpodobné, že EBK implementace není v tomto směru optimalizovaná.

Nejzajímavější pozorování je chování na velkých meshech: rozdíl kompresního poměru mezi EBK DELTA\_PARALLELOGRAM a Dracem se zmenšuje. To naznačuje, že samotný princip Edgebreaker konektivity a jednoduché predikce geometrie dává na větších datech smysluplné výsledky, i když stále nezaostřené na maximální kompresi jako Draco.

Další práce by měla zahrnovat systematické měření paměti, reprodukci a opravu 12 kvantizačních selhání, lepší kódování vertex reziduí a přesnější časové srovnání při stejné I/O hranici.
