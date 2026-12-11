# ForeverGold — specifica operativa per Claude Code

Versione del documento: 1.0 · 20 ottobre 2026  
Repository richiesto: https://github.com/DoctorB/forever-gold  
Workspace di sviluppo: `C:\Work\forever-gold`  
Prodotto: addon economico per **World of Warcraft: Forever**  
Asset associato: `ForeverGold-CurseForge.png`

## 1. Mandato dell'agente

Agisci come responsabile tecnico dell'addon. Trasforma questa specifica in incrementi funzionanti, verificabili e piccoli. Implementa, testa, documenta e prepara il pacchetto distribuibile; non fermarti a una proposta di architettura. Procedi autonomamente sulle decisioni reversibili. Se manca il client, sviluppa il core e i test offline, predisponi un addon diagnostico e indica esattamente le verifiche in gioco ancora necessarie.

Prima di modificare:

1. Leggi `AGENTS.md`, eventuale `CLAUDE.md`, README, licenze e configurazioni esistenti.
2. Controlla directory, stato Git, branch, remoti e modifiche dell'utente. Non cancellare né sovrascrivere lavoro preesistente.
3. Se il repository è già presente, riusalo. Se manca, verifica accesso al remoto e clona nella destinazione solo se compatibile con il contenuto esistente. Non inizializzare una storia concorrente per aggirare un remoto non accessibile.
4. Rileva client, build e interfaccia effettivi. Non assumere che Forever equivalga a Vanilla, Classic Era o Retail.
5. Crea `docs/STATUS.md`, `docs/API-AUDIT.md` e `docs/DECISIONS.md`; mantienili aggiornati a ogni milestone.

Per ogni incremento: registra obiettivo → implementa → esegui controlli pertinenti → aggiorna documentazione → riepiloga prove e limiti. Non dichiarare “testato in gioco” sulla base dei mock. Non pubblicare release, caricare su CurseForge o fare push senza autorizzazione specifica. La consegna locale include codice, test e ZIP.

**Stato iniziale verificato durante la preparazione:** la directory Windows indicata esiste e la sua enumerazione non ha mostrato contenuti. La pagina GitHub non è stata consultabile dal browser di ricerca; questo non prova che il repository sia inesistente o privato. Non è stato eseguito alcun test nel client.

## 2. Obiettivo e confini

ForeverGold individua occasioni economiche e spiega **perché** potrebbero essere convenienti:

- acquisto AH e vendita a un vendor;
- acquisto e rivendita AH;
- acquisto e disenchant;
- acquisto materiali, crafting e vendita;
- conversioni fra materiali, anche a più passaggi;
- in seguito, acquisto da vendor e rivendita AH.

L'utente deve vedere prezzo effettivo, quantità acquistabile, capitale richiesto, costi, profitto atteso, scenario prudente, freschezza, confidenza e requisiti. Un prezzo basso non è una vendita futura garantita.

MVP: diagnostica, scansione supportata dal client, normalizzazione, vendor arbitrage, storico locale, stima prudente di rivendita e UI di sola analisi. Disenchant, crafting e conversioni sono fasi successive, con contratti predisposti subito.

Esclusioni: bot di trading, acquisti automatici, controllo esterno del gioco, lettura della memoria, aggiramento di protezioni, RMT, manipolazione coordinata dei prezzi, trasferimenti fra mercati presentati come gratuiti o garantiti.

Le percentuali di opportunità e l'aneddoto “6 item su 3.370” della conversazione originaria **non sono una baseline verificata**. Non inserirli come promessa o requisito. Misura separatamente tipi di item, righe d'asta, unità, candidati e opportunità riconfermate; pubblica sempre il denominatore e la copertura.

## 3. Evidenze e verifica API obbligatoria

### Evidenze documentali disponibili

Il riferimento comunitario [API Forever](https://github.com/Atraeau/WoW-Addons/blob/main/docs/api/README.md) dichiara un'estrazione dal client build 70170, interfaccia 16001, datata 1 ottobre 2026. È una traccia utile, non una certificazione del client installato. [Auctioneer-Forever](https://github.com/NoobyGains/Auctioneer-Forever) descrive un port per l'API moderna. Non trapiantare senza verifica un addon 1.12/3.3.5.

Nel riferimento [C_AuctionHouse Forever](https://raw.githubusercontent.com/Atraeau/WoW-Addons/main/docs/api/Auction-Mail-Trade/C_AuctionHouse.md) sono documentati `ReplicateItems`, `SendSearchQuery` e `IsThrottledMessageSystemReady`. La descrizione delle ricerche indica 100 chiamate/minuto e rimanda alla replica per la scansione globale: è un tetto documentato, non un obiettivo di throughput. Gli esempi autogenerati contengono argomenti incoerenti con i tipi dichiarati: **non copiarli**.

Il [sorgente della documentazione Blizzard, mirror Retail](https://github.com/Gethe/wow-ui-source/blob/live/Interface/AddOns/Blizzard_APIDocumentationGenerated/AuctionHouseDocumentation.lua) conferma le famiglie di funzioni moderne; il branch `live` è mobile e non dimostra compatibilità Forever. Usarlo come confronto secondario.

### Matrice di indagine

Questi nomi sono candidati da verificare nel client, non un contratto già collaudato:

| Area | Simboli da controllare | Prova richiesta |
|---|---|---|
| Client | `GetBuildInfo`, `WOW_PROJECT_ID` | versione e interfaccia salvate nel report |
| Replica | `ReplicateItems`, `GetNumReplicateItems`, `GetReplicateItemInfo`, `GetReplicateItemLink` | sequenza eventi, campi, indici, completezza |
| Ricerca | `SendSearchQuery`, `GetItemSearchResultInfo`, `GetCommoditySearchResultInfo` | ItemKey, quantità, prezzi totali/unitari |
| Scheduling | `IsThrottledMessageSystemReady` | comportamento di throttle e ripresa |
| Acquisto | `PlaceBid`, `StartCommoditiesPurchase`, `ConfirmCommoditiesPurchase` | restrizioni, preventivo e conferma |
| Depositi | `CalculateItemDeposit`, `CalculateCommodityDeposit` | durata, risultato assente, rimborso |
| Item | `C_Item.GetItemInfo` | cache e prezzo vendor |
| Professioni | `C_TradeSkillUI.GetRecipeInfo`, `GetRecipeSchematic` | ricetta appresa, reagenti, output |

I nomi AH della tabella appartengono a `C_AuctionHouse`. I dettagli di item e professioni sono nei riferimenti [C_Item](https://raw.githubusercontent.com/Atraeau/WoW-Addons/main/docs/api/Items-Inventory/C_Item.md) e [C_TradeSkillUI](https://raw.githubusercontent.com/Atraeau/WoW-Addons/main/docs/api/Professions-Crafting/C_TradeSkillUI.md): `GetItemInfo` espone `sellPrice`; `GetRecipeSchematic` riceve recipeSpellID, isRecraft e un recipeLevel opzionale. La presenza del simbolo non prova disponibilità dei dati nel contesto corrente.

### Procedura di audit

Per ogni funzione necessaria registra: fonte e commit, build, firma, tipi restituiti, unità monetaria, contesto richiesto, eventi, restrizioni, esito runtime, data e fallback. Stati ammessi: `documented`, `present`, `runtime_verified`, `unsupported`, `unknown`.

Realizza `/fg diagnostics` con controlli di presenza non distruttivi. Non invocare acquisti, vendita, crafting o cancellazione per “testare” l'esistenza. Le verifiche mutative sono manuali, con un oggetto economico scelto dall'utente.

Esamina l'UI e l'APIDocumentation della **stessa build** del client, dove disponibili. Registra gli eventi effettivi; candidati includono `AUCTION_HOUSE_SHOW`, `AUCTION_HOUSE_CLOSED`, `REPLICATE_ITEM_LIST_UPDATE`, `ITEM_SEARCH_RESULTS_UPDATED`, `COMMODITY_SEARCH_RESULTS_UPDATED` e notifiche di throttle. Non registrare indiscriminatamente eventi ipotetici: un evento sconosciuto può produrre errore.

Verifica anche:

- disponibilità e cooldown della replica: non codificare “15 minuti” come verità universale;
- paginazione e notifiche intermedie;
- AH, fazioni e ruleset realmente condivisi: non fondere mercati per deduzione;
- commodity contro oggetto individuale: non inferire solo dallo stack massimo;
- commissioni e depositi effettivi, senza fissare 5%/15% come regola Forever;
- persistenza dopo `/reload`, logout/login e riavvio completo;
- valori mancanti, dati non accessibili e restrizioni di sicurezza.

Se una capacità non è dimostrata, disabilita il relativo pulsante e spiega il motivo. Non simulare dati reali per far sembrare completo il prodotto.

## 4. Architettura proposta

Usa Lua compatibile con il runtime verificato. Il core economico deve essere puro, indipendente da frame ed eventi WoW. Evita dipendenze obbligatorie non necessarie; librerie opzionali devono avere versione e licenza registrate.

```text
ForeverGold/
  ForeverGold.toc
  Core/Bootstrap.lua
  Core/Capabilities.lua
  Core/EventBus.lua
  Core/Scheduler.lua
  Compat/ClientAdapter.lua
  Compat/AuctionHouse.lua
  Compat/Items.lua
  Compat/Professions.lua
  Data/Schema.lua
  Data/Store.lua
  Data/Migrations.lua
  Data/History.lua
  Data/Recipes.lua
  Data/Disenchant.lua
  Economy/Money.lua
  Economy/MarketValue.lua
  Economy/Costs.lua
  Economy/Depth.lua
  Economy/Risk.lua
  Strategies/Vendor.lua
  Strategies/Resale.lua
  Strategies/Disenchant.lua
  Strategies/Crafting.lua
  Strategies/Conversion.lua
  Services/Scanner.lua
  Services/Opportunities.lua
  Services/Transactions.lua
  UI/Main.lua
  UI/Details.lua
  UI/Settings.lua
  UI/Tooltips.lua
  Locales/enUS.lua
  Locales/itIT.lua
  Media/ForeverGold.tga
tests/
  fixtures/
docs/
scripts/
assets/ForeverGold-CurseForge.png
```

Adatta la struttura a un eventuale repository esistente. Ordine TOC esplicito: namespace e localizzazione → core → adapter → dati → economia → strategie → servizi → UI → avvio. Nessun `require` di sistema nel pacchetto in gioco.

Contratti interni, **non API Blizzard**:

```lua
AuctionAdapter:GetCapabilities()
AuctionAdapter:StartSnapshot(request, callbacks)
AuctionAdapter:Search(itemKey, callbacks)
ItemProvider:Resolve(itemKey, callback)
History:Record(snapshot)
MarketValue:Estimate(itemKey, marketKey, asOf)
Strategy:Evaluate(context) -- restituisce zero o più Opportunity
TransactionController:Prepare(opportunity) -- nessuna spesa
```

Inietta orologio, adapter, store e logger. L'economia non legge globali del gioco; riceve record normalizzati. Il controller delle transazioni è separato dallo scanner: nessun percorso da timer/evento di analisi a una spesa.

## 5. Modello dati

Denaro in copper interi. Non trasformare `nil` in zero. Convalida finitezza, segno, quantità e intervallo numerico sicuro prima dei calcoli; se il client restituisce tipi monetari speciali, normalizzali solo tramite modalità supportate, senza conversioni lossy. Per `buyout / quantity` conserva il rapporto o usa arrotondamenti conservativi; confronta preferibilmente totali.

- **MarketKey:** prodotto, regione, realm/cluster o identità verificata dell'AH, ruleset, fazione dove rilevante, versione del modello. Campo sconosciuto significa partizione isolata, non mercato globale.
- **ItemKey:** itemID e varianti realmente rilevanti: suffix, livello, bonus, qualità o altri attributi verificati. Conserva il link originale quando utile. Se la replica non espone una variante necessaria, marca `variantUnknown` ed escludi valutazioni che la richiedono.
- **Listing:** scanID, marketKey, itemKey, auctionID se disponibile, quantità, buyout totale, prezzo unitario derivato, bid separato, commodity, timestamp, sorgente, completezza, stato di risoluzione. Il bid non è un prezzo acquistabile subito.
- **Snapshot:** inizio/fine, modalità, scope, copertura, build, stato, conteggi validi/scartati/incompleti. Una scansione non è atomica.
- **PriceBucket:** periodo, campioni indipendenti, min, mediana, quantili, profondità osservata, dispersione e freschezza. Non chiamare “volume venduto” la quantità in vendita.
- **Opportunity:** strategia, input/output, quantità eseguibile, costo totale, ricavo prudente/base, profitto, ROI, capitale, confidenza, vincoli, scadenza, motivi di esclusione e provenance.
- **LedgerEntry:** evento osservato, acquisto/vendita/costo/deposito/rimborso, riferimenti, stato di riconciliazione. Separare profitto realizzato e stimato.

Evita di salvare nomi dei venditori: non servono al modello. Deduplica con auctionID quando affidabile; una commodity aggregata non equivale a una singola asta identificabile.

## 6. Scanner AH

Macchina a stati:

```text
IDLE → WAITING_FOR_AH → REQUESTED → RECEIVING → NORMALIZING → COMPLETE
                                   ↘ THROTTLED → REQUESTED
                                   ↘ FAILED / CANCELLED / PARTIAL
```

La scansione parte da un'azione dell'utente con AH aperta. Replica globale solo se verificata; altrimenti osservazione delle ricerche dell'utente e watchlist limitata. Non sostituire la replica con una scansione esaustiva tramite migliaia di ricerche.

Un solo task AH in volo per il nostro scheduler. Ogni task ha generationID, scope, itemKey attesa, timeout, retry limitato e motivo. Gli eventi non sempre contengono un request ID: serializza le operazioni, confronta chiave e stato e invalida la generazione alla cancellazione. Un semplice token locale non rende correlabili risposte prive di identificatore.

Rispetta lo stato di prontezza, usa backoff con jitter e numero massimo di tentativi; il server è autorevole. Chiudere l'AH annulla timer e nuove richieste, marca il dataset incompleto e invalida preventivi.

Leggi i risultati in blocchi con budget temporale per frame. Obiettivo iniziale configurabile: circa 2 ms di lavoro per frame, da misurare sul client, non una garanzia. Caricamento item asincrono con coda limitata, deduplica e timeout: una cache fredda non deve bloccare la UI.

Regole:

1. Un browse result aggregato è un indice di scoperta, non una quotazione eseguibile.
2. Pagina finché il protocollo verificato segnala altri dati; non dedurre completezza dal solo conteggio.
3. Non appendere due volte lo stesso risultato dopo un evento duplicato.
4. Nessuna riga priva di buyout valido diventa un affare immediatamente acquistabile.
5. Lo storico distingue snapshot completi da osservazioni parziali.
6. Se un altro addon o la UI cambia la ricerca, sospendi il task ambiguo; non sostituire globali né impadronirti dell'AH.
7. Prima di qualsiasi acquisto assistito, rifai una ricerca mirata e rivaluta prezzi e quantità.

Il messaggio “scansione completata” richiede completezza dimostrata per lo scope dichiarato; altrimenti mostra “osservazione parziale”.

## 7. Storico e stima del valore

Usa SavedVariables dichiarate nel TOC (`ForeverGoldDB` e, se necessario, `ForeverGoldCharDB`). Versiona lo schema; migrazioni idempotenti su copia con recupero dei dati incompatibili. Carica soltanto dopo l'evento del proprio addon e non sovrascrivere il DB a ogni login.

La persistenza va provata sulla build effettiva. Se il client non rilegge i dati, attiva esplicitamente modalità sessione. Non affermare di possedere uno storico persistente. Eventuale esportazione manuale tramite casella di testo, con schema, limite di dimensione e validazione; import mai eseguito con `loadstring` o codice Lua arbitrario.

Politica iniziale, modificabile con misure: dettagli recenti per 7 giorni, aggregati giornalieri per 90 giorni, limite di 10.000 chiavi e budget stimato di 20 MB serializzati. Evizione LRU dei dettagli non seguiti, nessuna cancellazione silenziosa del ledger. Mostra occupazione stimata e consenti reset selettivo confermato.

Algoritmo iniziale originale, da calibrare:

1. Per ogni intervallo indipendente calcola un prezzo robusto da offerte valide, con peso limitato per venditore/listing quando disponibile. Non lasciare che una montagna di aste alte stabilisca da sola il valore.
2. Aggrega intervalli con mediana o quantile basso, pesando la freschezza senza considerare dieci scansioni consecutive dieci mercati indipendenti.
3. Mantieni finestre 1/7/30 giorni, dispersione e numerosità. Quantili esatti su campioni piccoli; aggregatore deterministico sui grandi.
4. Il prezzo prudente di rivendita è il minore fra riferimento storico robusto e concorrenza attuale sostenibile, meno un buffer esplicito. La quantità economica limita l'uso di un singolo prezzo.
5. Escludi dal riferimento, dove identificabili, l'asta candidata e le proprie aste; non assumere di poter rivendere tutte le unità al prezzo successivo dopo aver comprato l'offerta più bassa.
6. In cold start mostra “storico insufficiente”, il prezzo corrente e lo scenario; niente alta confidenza per il solo sconto percentuale.

Una sparizione può essere vendita, cancellazione, scadenza o cambio di copertura. La velocità di vendita si stima dalle proprie operazioni riconciliate o da dati con definizione esplicita, non da differenze ingenue fra snapshot.

## 8. Motore economico

Definizioni per un lotto:

```text
B      = costo effettivo di acquisto dell'intero lotto
R      = ricavo lordo di rivendita ipotizzato
f      = commissione verificata oppure scenario dichiarato
L      = depositi persi attesi per fallimenti/cancellazioni
X      = altri costi effettivi, inclusi reagenti e conversioni
profit = R × (1 − f) − B − L − X
ROI    = profit / (B + X), solo se denominatore > 0
R_BE   = (B + L + X) / (1 − f), per 0 ≤ f < 1
```

Arrotonda costi verso l'alto e ricavi verso il basso secondo la semantica verificata. Un deposito rimborsato è capitale temporaneamente immobilizzato, non costo definitivo; non contarlo due volte con il valore netto della posta. Un deposito perso resta costo anche senza vendita.

Per orizzonte H, se esiste una probabilità di vendita p supportata da dati:

```text
EV_H = p × ricavo_netto_se_venduto
     + (1 − p) × valore_residuo_netto_a_H
     − B − costi_attesi_a_H
```

Il valore residuo è inventario, non profitto realizzato. Se p è sconosciuta, mostra scenari e non una falsa previsione numerica.

**Profondità:** per comprare q unità, somma i livelli effettivamente necessari. Mai moltiplicare il prezzo minimo per tutto q. Per vendere, limita la quantità suggerita secondo liquidità e capitale: le offerte di vendita non sono ordini di acquisto e non provano assorbimento.

Esempio sintetico di test: B=10.000 copper, R=12.000, f=0,05, L=500, X=0 → profitto=900 copper, ROI=9%, pareggio lordo arrotondato in alto=11.053. Il 5% qui è **un input di test**, non una tariffa confermata Forever.

## 9. Strategie

### 9.1 Vendor arbitrage

`profitVendor = quantità × prezzoVendorUnitario − B − altriCostiReali`.

Nessuna commissione AH sulla vendita all'NPC. Risolvi item e quantità, verifica vendibilità e prezzo effettivo; escludi item senza prezzo, bound non pertinenti, aste senza buyout e dati incompleti. Per un oggetto danneggiato considera il ricavo effettivo invece di assumere quello standard.

Classifica “margine vendor verificato” solo se i dati necessari sono confermati; rimane il rischio di asta scomparsa o prezzo cambiato. Mostra spazio borse e disponibilità di denaro. La vendita al vendor resta manuale nel MVP.

### 9.2 Rivendita AH

Usa prezzo prudente, commissione, depositi persi, profondità e concentrazione del portafoglio. Filtri con valore iniziale sperimentale: almeno 15% ROI e 10 silver netti; entrambi configurabili e dichiarati come scelte di prodotto. Ordina per profitto prudente entro i vincoli, non per sconto più grande.

Senza commissione nota, mostra scenari e declassa la raccomandazione. Una sola asta concorrente altissima non giustifica l'affare. Considera volatilità, aggiornamenti, eventi stagionali e nuovi contenuti come possibili discontinuità.

### 9.3 Disenchant

`EVoutput = somma_j(probabilitàEsito_j × valoreNettoPaniere_j)`.

Ogni esito rappresenta un paniere completo: evita doppio conteggio di materiali mutuamente esclusivi. Dataset versionato per ruleset/build, con fonte, licenza, dimensione del campione e requisiti. Non importare tabelle Retail o Vanilla come certe su Forever.

Verifica skill, professione, qualità, classe, livello, disenchantabilità e vincoli dell'oggetto. Se mancano probabilità attendibili, disabilita il ranking DE e consenti soltanto uno scenario manuale etichettato.

Mostra EV, rischio di perdita e intervallo/distribuzione ove calcolabile. Per piccole quantità, un valore atteso positivo può avere alta probabilità di perdita. Includi commissioni sugli output venduti in AH, depositi attesi, tempo e costo opportunità. Il costo di acquisto va contato una sola volta.

### 9.4 Crafting

Modella ricetta, reagenti, output per craft, professione/skill, ricetta conosciuta, strumenti, stazione, cooldown, binding e condizioni. Osserva le ricette disponibili tramite il client; non promettere un catalogo completo se non è accessibile.

`profitCraft = ricavoNettoOutput − costoReagenti − costiExtra − depositiPersiAttesi`.

Materiali in borsa non sono gratis: mostra costo monetario incrementale e costo economico opportunità separatamente. Il costo opportunità è il valore netto della migliore alternativa realisticamente accessibile, non automaticamente il prezzo pieno AH.

Supporta quantità di output multiple, prezzi per profondità e arrotondamento al numero intero di craft. Le rese casuali richiedono distribuzioni. Proc o statistiche di crafting moderne sono disabilitate finché non osservate nel ruleset. Se il prodotto è bound, niente ricavo AH.

### 9.5 Conversion arbitrage

Grafo di ricette/conversioni con input e output multipli, rapporti, costi, cooldown e requisiti. Esempi da abilitare solo se verificati: minerale→barra, materiale grande→piccoli, essenze, trasmutazioni, acquisto vendor→craft→vendor.

Usa ricerca limitata, inizialmente massimo tre passaggi, su un registro di risorse simulato: consuma input, aggiunge output, aggiorna profondità residua e cooldown. Non usare soltanto un grafo di tassi astratti, perché molteplicità e stock contano.

Blocca cicli durante la ricerca; un ciclo apparentemente redditizio va analizzato separatamente con disponibilità finita. Nessun “profitto infinito”. Deduplica percorsi equivalenti e non assegnare lo stesso materiale a più strategie contemporaneamente.

### 9.6 Vendor → AH, fase successiva

Tratta stock limitato, prezzo con reputazione, binding, viaggio e concorrenza come vincoli. Nessuna scansione remota dei vendor non visitati spacciata per dato live. Il prezzo AH alto non garantisce domanda per un oggetto facilmente reperibile.

## 10. Rischio, ranking e allocazione

Separa **qualità dei dati**, **rischio di mercato** e **fattibilità**. Confidenza iniziale è un punteggio euristico etichettato, non probabilità di guadagno.

Hard gate: dati prezzo validi, mercato corretto, variante corretta, quantità disponibile, requisiti soddisfatti, operazione consentita e quote fresca per eventuale acquisto.

Vincoli iniziali configurabili: budget totale scelto dall'utente, riserva liquida, massimo 10% del budget su un item e 25% su una categoria. Sono default prudenti di progetto, non raccomandazioni universali.

Ordinamento suggerito: margine vendor confermato → profitto prudente positivo con buona evidenza → opportunità speculative. Dentro ogni classe mostra profitto, ROI, capitale e tempo; non nascondere tutto in un solo numero.

Fattori di penalità: dati vecchi/parziali, pochi campioni indipendenti, dispersione, concentrazione, capitale bloccato, output poco scambiato, probabilità DE incerte, cooldown e accesso a vendor/stazioni.

## 11. UI e flusso utente

Interfaccia nativa WoW, leggibile, ridimensionabile, localizzazione enUS con itIT. Nessuna dipendenza da una risoluzione fissa. Palette oro/smeraldo con etichette e simboli oltre ai colori.

Schede: **Opportunità · Storico · Professioni · Portafoglio · Impostazioni**. Diagnostica accessibile da impostazioni e `/fg diagnostics`.

Tabella opportunità: item, strategia, quantità, costo totale, ricavo stimato, profitto prudente, ROI, rischio, età dati. Filtri per budget, professione, vendor, margine e watchlist. “Nessun risultato” distingue assenza di affari, dati insufficienti e funzionalità non supportata.

Dettaglio: formula espansa, fonti, variante, profondità, vincoli, scenari e motivi della confidenza. Grafico storico distingue prezzi richiesti e vendite personali, con buchi nei dati e nessuna interpolazione ingannevole.

Pulsanti scanner: Avvia, Pausa quando tecnicamente possibile, Annulla; mostra scope e stato. `/fg` apre la UI; `/fg scan` richiede AH aperta e avvia solo lettura; `/fg reset` apre conferma selettiva.

MVP: “Apri ricerca” porta alla UI nativa. In una fase successiva, compra assistita con preventivo riepilogativo e conferma utente. Ogni cambio di prezzo/quantità invalida la conferma precedente.

Notifiche locali aggregate, con soglia e cooldown. Niente spam in chat o suono per ogni riga.

## 12. Limiti di automazione e sicurezza

La policy ufficiale [UI Add-On Development Policy](https://us.forums.blizzard.com/en/wow/t/ui-add-on-development-policy/24534) è un riferimento di distribuzione e comportamento; ricontrollala prima del rilascio. L'accessibilità di una funzione non basta a dimostrare che qualsiasi uso automatizzato sia consentito.

Vincoli di prodotto:

- automatizzare analisi, calcoli, caching e letture consentite;
- richiedere un'azione intenzionale per ogni operazione che spende, vende, distrugge, crea o cancella;
- usare il percorso nativo quando i requisiti di sicurezza non sono dimostrati;
- nessuna catena compra→posta→cancella attivata da timer, nessun click sintetico o workaround;
- rispettare combat lockdown, secure execution, taint, throttle e valori protetti;
- non usare `pcall` come aggiramento: serve a contenere un errore, non a rendere autorizzata l'operazione;
- nessun accesso HTTP o scrittura arbitraria di file presunto dall'addon; eventuali companion futuri sono progetti separati e non controllano il gioco;
- nessun codice ricevuto via import o chat, nessuna telemetria di default.

Flusso transazionale eventuale: selezione → refresh → preventivo → conferma → richiesta → evento/esito autorevole → riconciliazione. Per commodity, gestire il preventivo specifico e la sua scadenza; per oggetti individuali, identità d'asta e buyout. Non eseguire retry automatico di una spesa con esito incerto. Mantieni stato “da verificare” e controlla l'esito.

Non vendere né disenchantare oggetti protetti/favoriti o spostati dopo la selezione. Rivalida posizione e identità immediatamente prima del gesto. Nel MVP non implementare queste azioni.

## 13. Test e criteri di accettazione

Usa un runner Lua compatibile; Busted va bene se disponibile, altrimenti un harness minimale riproducibile. Lint con configurazione dei globali WoW, senza “silenziare tutto”. CI offline senza account né credenziali.

### Test deterministici essenziali

| Caso | Risultato atteso |
|---|---|
| Vendor: 20 unità × 50 copper, buyout 700 | margine 300, nessuna commissione di rivendita |
| Buyout totale 10.000, quantità 20 | unitario 500, nessuna moltiplicazione doppia |
| 2 unità a 100 e 3 a 200, acquisto 4 | costo 600, non 400 |
| Esempio economico §8 | profitto 900 e pareggio 11.053 |
| Prezzo/cache assente | sconosciuto, nessun falso affare |
| Deposito rimborsato vs perso | solo il perso riduce il profitto finale |
| DE: 50% output netto 400, 50% 800; costo 500 | EV profitto 100, probabilità di perdita 50% |
| 2 output per craft, fabbisogno 3 | due craft, 4 output, reagenti consumati per due |
| Variante o mercato differente | storico non condiviso |
| Conversione ciclica | arresto e nessuna duplicazione di risorse |
| Import malformato/oversize | rifiutato senza esecuzione né perdita DB |

Proprietà: costo di acquisto non diminuisce aumentando q; profitto non aumenta aumentando commissioni a parità di tutto il resto; nessuna strategia usa più risorse dello stock; vendor indipendente dalla fee AH; una scansione incompleta non aumenta artificialmente la confidenza.

### Replay scanner

Fixture con eventi ritardati, duplicati, mancanti e fuori ordine; throttle, AH chiusa, riapertura, pagine incomplete, cache fredda, altro addon che cambia ricerca. Verifica cancellazione timer, numero limitato di retry e nessuna operazione di spesa.

### In gioco, con esito registrato

- carica su client esatto senza errori Lua;
- controlla apertura/chiusura AH e fixture reali di almeno un oggetto individuale e una commodity se supportata;
- confronta manualmente quantità, buyout e prezzo vendor;
- verifica quote cambiata, asta scomparsa e fondi insufficienti;
- prova persistenza nei tre passaggi previsti;
- verifica coesistenza con un addon AH diffuso, almeno due risoluzioni e scale UI;
- misura frame time e memoria su dataset rappresentativo;
- controlla azioni bloccate in contesti non consentiti senza taint.

Nessun acquisto reale richiesto per il rilascio del MVP di sola analisi. Le funzioni transazionali restano disabilitate finché non collaudate.

Definition of Done: test offline verdi; report riproducibile; nessun TODO critico nel percorso rilasciato; migrazioni provate; ZIP installabile; limiti visibili; verifica client completata oppure release esplicitamente marcata **alpha non verificata in gioco**.

## 14. Packaging e distribuzione

TOC: `Interface` dalla build verificata, titolo ForeverGold, versione coerente, autore, note, SavedVariables, ordine file e dipendenze reali. Non usare automaticamente il valore 16001 storico.

ZIP con una sola cartella radice `ForeverGold/`, immediatamente contenente il TOC. Escludi `.git`, test, cache, fixture, credenziali, file temporanei e dati personali. Includi licenza scelta dal proprietario, attribuzioni e licenze delle dipendenze. Non copiare codice di altri addon senza rispettarne la licenza.

Script PowerShell di build con percorsi validati, staging nella directory di lavoro e nessuna cancellazione ricorsiva fuori dallo staging verificato. Controlla ogni file elencato dal TOC, riferimenti case-sensitive, versione e contenuto dello ZIP. Produci checksum SHA-256.

Consegne: ZIP, README installazione/uso, CHANGELOG, matrice compatibilità, elenco limiti, istruzioni rollback e backup SavedVariables. SemVer iniziale `0.1.0-alpha.1`, feature flag per funzioni sperimentali.

L'icona CurseForge fornita è un asset originale con simbolo dell'infinito dorato, monete e smeraldo su fondo scuro. Mantieni il PNG per la pagina progetto; per l'addon genera separatamente TGA/BLP nel formato effettivamente supportato e aggiorna il TOC/percorso texture dopo prova. Non presumere che un PNG web sia una texture caricabile nel client.

La [guida CurseForge](https://support.curseforge.com/support/solutions/articles/9000199552-project-submission-guide-and-tips) richiede un avatar PNG quadrato di almeno 400×400 e grafica originale; 512×512 soddisfa il requisito dimensionale. La disponibilità di categoria/game version Forever e l'approvazione del progetto vanno verificate al momento del caricamento.

## 15. Roadmap con gate

| Fase | Deliverable | Gate di uscita |
|---|---|---|
| 0 — Scoperta | audit repo/client, diagnostica, decisioni | capacità e unknown documentati; nessuna API inventata |
| 1 — Fondamenta | core puro, money, schema, fixture, CI | test economici e migrazioni verdi |
| 2 — Scanner | replica o fallback limitato, normalizzazione | replay robusti; completezza corretta |
| 3 — MVP | vendor, rivendita prudente, storico, UI, ZIP alpha | dati spiegabili, zero spese automatiche |
| 4 — Professioni | DE e crafting con dataset tracciati | requisiti e rese verificati; output ignoti esclusi |
| 5 — Conversioni | pianificatore finito e budget condiviso | nessun ciclo infinito o doppio uso di stock |
| 6 — Assistenza | eventuali acquisti/post assistiti e ledger | API/restrizioni/esiti collaudati nel client |
| 7 — Release | performance, documentazione, pacchetto finale | checklist client e distribuzione completata |

Non bloccare le fasi offline per dati client mancanti. Non promuovere però feature non verificate a stabili. Un dataset DE non disponibile non impedisce di consegnare un buon scanner vendor.

## 16. Primo ciclo concreto per Claude Code

Esegui ora:

1. Ispeziona `C:\Work\forever-gold` e il remoto senza modifiche distruttive.
2. Produci audit iniziale, scegli struttura compatibile e registra le domande tecniche ancora aperte.
3. Crea bootstrap, comando diagnostico e adapter con feature detection.
4. Implementa money, profondità, vendor e resale come funzioni pure, con i test della tabella.
5. Implementa scanner con un fake adapter e replay prima di collegarlo al client.
6. Aggiungi UI in modalità demo esplicitamente etichettata e poi dati reali tramite adapter.
7. Prepara il primo ZIP alpha con istruzioni di prova. Continua sulle fasi successive se i gate sono soddisfatti.

Il report di fine sessione deve riportare: file/funzionalità implementati, test effettivamente eseguiti, build verificata, limiti, prossimo gate e percorso del pacchetto. Per ogni blocker indica il minimo dato o test necessario a sbloccarlo. Non scambiare l'assenza di errori nei mock per prova del comportamento del server.

## 17. Registro delle fonti e delle assunzioni

Fonti consultate il 20 ottobre 2026; i link su branch mobili devono essere sostituiti con commit immutabili durante l'implementazione:

- [Repository destinazione](https://github.com/DoctorB/forever-gold): accesso web non riuscito durante questa preparazione.
- [Indice estrazione API Forever](https://github.com/Atraeau/WoW-Addons/blob/main/docs/api/README.md): dichiarazione build e provenienza; fonte comunitaria da confrontare con client.
- [C_AuctionHouse Forever](https://raw.githubusercontent.com/Atraeau/WoW-Addons/main/docs/api/Auction-Mail-Trade/C_AuctionHouse.md): simboli, firme e limiti documentati; esempi autogenerati non affidabili.
- [C_Item Forever](https://raw.githubusercontent.com/Atraeau/WoW-Addons/main/docs/api/Items-Inventory/C_Item.md): metadati item e sellPrice.
- [C_TradeSkillUI Forever](https://raw.githubusercontent.com/Atraeau/WoW-Addons/main/docs/api/Professions-Crafting/C_TradeSkillUI.md): discovery professioni e schema ricette.
- [Mirror documentazione Blizzard AH](https://github.com/Gethe/wow-ui-source/blob/live/Interface/AddOns/Blizzard_APIDocumentationGenerated/AuctionHouseDocumentation.lua): confronto tecnico, non prova Forever.
- [Auctioneer-Forever](https://github.com/NoobyGains/Auctioneer-Forever): evidenza di port per API moderna; non dipendenza proposta.
- [Policy addon Blizzard](https://us.forums.blizzard.com/en/wow/t/ui-add-on-development-policy/24534): riferimento ufficiale da rileggere prima della distribuzione.
- [Requisiti progetto CurseForge](https://support.curseforge.com/support/solutions/articles/9000199552-project-submission-guide-and-tips): requisiti grafici e submission.

Architettura, formule, soglie, budget, retention e roadmap sono specifiche di progetto proposte in questo documento. Fee, liquidità, percentuali di affari, probabilità DE, rese, cooldown e identità dei mercati non sono certificati: devono essere misurati o dichiarati come scenari.
