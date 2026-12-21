# Devmenu

Een klein menu om je lokale dev-omgevingen te starten, te stoppen en te openen. De projecten kunnen op Windows of in WSL draaien. Het werkt alleen op Windows.

## Wat het doet

- **Popup** met een kaartje per project:
  - een statuslampje: draait, deels/poort bezet of uit. Een draaiend project met een URL krijgt ook een HTTP-check: een 5xx-fout of geen antwoord binnen 3 seconden maakt het lampje "deels";
  - een start/stop-knop en een openknop;
  - CPU- en geheugengebruik met een grafiekje (twee lijnen) van de laatste 30 metingen. Bij Windows-projecten telt de hele procesboom, bij WSL-projecten de eigen processen in WSL plus de DDEV-containers van het project;
  - een live log om uit te klappen;
  - een rechtsklikmenu met links, de projectmap en het logbestand.
- **Werkfuncties per project** (idee van het devmenu van Maurice):
  - **Git-status** achter de naam, bijvoorbeeld `main ●3 ↑1 ↓2`. De status wordt elke 30 seconden lokaal gelezen, zonder fetch.
  - **Fetch** en **Pull (alleen fast-forward)** in het rechtsklikmenu. Pull doet hij alleen bij een schone werkmap; hij doet nooit een merge, rebase, reset of push.
  - **Clean & herstart** voor .NET-projecten:
    - stoppen;
    - `dotnet build-server shutdown`;
    - alleen `bin`/`obj` naast de eigen `.csproj` verwijderen;
    - opnieuw starten.

    Je krijgt eerst een bevestiging met de exacte mappen.
  - **Openen in een privévenster**, met de standaardbrowser en de juiste vlag, en **Openen in VS Code / Rider** (alleen als ze geïnstalleerd zijn).
  - **Ticketbadge** met het aantal open storybloq-tickets. Een klik opent een terminal met `claude /tickets`.
- **Systeemvak**: het devmenu blijft in het systeemvak.
  - `Esc` of het kruisje verbergt het venster; **Afsluiten** in het menu van het icoon stopt het echt. Blijft het toch hangen, dan stopt **Geforceerd afsluiten** het direct (je projecten blijven draaien).
  - Via dat menu start of stop je ook projecten en groepen.
  - Het start standaard mee met Windows. Dat zet je uit met **Met Windows opstarten** in hetzelfde menu.
- **Meldingen**: je krijgt een melding als een project vanzelf stopt, of als het 60 seconden na de start nog niet bereikbaar is. Een klik op de melding opent het log van dat project.
- **Groepen als tabjes**: **Alle** plus een tabje per groep, bijvoorbeeld api + frontend. Een project mag in meerdere groepen.
  - **Groep starten** start de projecten op volgorde: na elk project wacht het devmenu tot de hoofdpoort luistert (maximaal 90 seconden). Stoppen gaat in omgekeerde volgorde.
  - Een project zet je in een groep via het rechtsklikmenu (**Groepen**) of in de editor, onder **Groepen**. Daar maak je ook nieuwe groepen.
- **Websites**: onder de kaartjes staat een blok met je eigen lijst websites, bijvoorbeeld productie en test.
  - Per site zie je **Online**, **Waarschuwing** of **Offline**, de HTTP-code en de reactietijd. Een klik op een regel opent de site.
  - Online is een code onder 400. Een 4xx-code, bijvoorbeeld een testsite achter een wachtwoord, geeft een waarschuwing. Een 5xx-code, geen antwoord binnen 10 seconden of een fout in het certificaat telt als offline.
  - Elke site heeft een eigen interval (15-3600 seconden). Na een fout controleert het devmenu de site na 15 seconden opnieuw.
  - Na twee fouten op rij krijg je een melding dat de site offline is, en weer een melding als hij terug is. Ook als het venster verborgen is.
  - Sites beheer je via het potlood in het blok. Met **Testen** vraag je een URL direct een keer op.
  - Het devmenu doet alleen een gewone GET, zonder login of cookies.
- **Notities**: een notitieblok met markdown, algemeen of per project.
  - Openen via de notitieknop in de kop, het menu in het systeemvak, of overal met `Ctrl+Alt+N` (nieuwe notitie). Op een projectkaart staat het aantal notities; een klik toont de notities van dat project. Via het rechtsklikmenu maak je er een.
  - De editor toont de opmaak direct: koppen, lijsten die doorlopen op Enter, checkboxen die je aanklikt, tabellen, citaten, links en codeblokken met kleuren per taal (o.a. PHP, JS/TS, bash, PowerShell, SQL, JSON, YAML). De tab **Markdown** laat de bron zien.
  - **Kopieer opgemaakt** (`Ctrl+Shift+C`) zet de notitie met opmaak en codekleuren op het klembord, voor Outlook, Teams en Word. Plakken vanuit een webpagina of Word wordt omgezet naar markdown. Een geplakte schermafbeelding komt in een map `img` naast de notitie.
  - Alles wordt vanzelf opgeslagen. De eerste regel is de titel en ook de bestandsnaam.
  - Je kunt een notitie ook in VS Code bewerken. Komt het devmenu weer in beeld, dan haalt het die wijziging op. Heb je in beide iets veranderd, dan kies je **Herladen** of **Overschrijven**.
  - Zoeken (`Ctrl+F`) zoekt in titels en tekst. Verwijderen gaat naar de Prullenbak.
  - Nodig: de Microsoft Edge WebView2 Runtime (zit standaard in Windows 11). De notitiepagina laadt niets van internet.
- **Zoeken**: met `/` of `Ctrl+K` filter je op naam, key of branch. `Enter` start of stopt de eerste treffer.
- **Toetsen**: `1`-`9` starten of stoppen een project.
- **Poort al in gebruik**: start je een project waarvan de poorten bezet zijn door een ander project, dan vraagt het devmenu wat je wilt: dat project stoppen en dit project starten, of annuleren. Na het stoppen wacht het tot de poorten vrij zijn (maximaal 60 seconden). Is een poort bezet door een proces dat bij geen project hoort, dan zie je de naam en de PID van dat proces en kies je tussen dat proces stoppen en dit project starten, of annuleren. Dit werkt ook in het terminalmenu.
- **Docker-overzicht**: klik op **Docker actief** in de kop. Je ziet:
  - de containers en het schijfgebruik van Docker Desktop en WSL;
  - een knop die alleen gestopte containers opruimt. Volumes, images en databases blijven staan.
- **Projecten bewerken** via het potlood: toevoegen, wijzigen, de volgorde aanpassen en verwijderen.
  - Elke wijziging wordt gecontroleerd.
  - Een stopcommando dat data verwijdert wordt geweigerd, bijvoorbeeld `down -v`, `ddev delete` of `migrate:fresh`.
  - Bij elke opslag komt er een backup.
  - Met de knoppen **Kopiëren** en **Plakken** geef je een project door aan een collega, als tekstblok. Plakken leest alleen gegevens, nooit code.
- **Windows en WSL**:
  - Windows-projecten draaien via `pwsh`;
  - WSL-projecten draaien via bash, met nvm geladen;
  - Docker Compose en DDEV worden herkend.
- **Bijwerken**: het devmenu kijkt bij het starten en elke 6 uur of er een nieuwe release is. Is die er, dan klik je op **Bijwerken naar …** onderin. De nieuwe exe wordt gecontroleerd (controlegetal en versie) en het devmenu herstart vanzelf; de oude versie stopt daarbij geforceerd. Klik op het versienummer naast de titel om direct op updates te controleren.
- **Scherp op elk scherm**: het devmenu schaalt mee met de schaal van het scherm waarop het staat, ook als je het naar een ander scherm sleept.
- **Thema's**: alle 13 thema's uit de KM-huisstijl, met Keukenmagazijn Light als standaard, en de tekstgrootte Klein, Normaal of Groot. Ze staan achter de paletknop.
- **SSH-servers**: de knop **SSH-servers** onderin (of `Ctrl+Shift+S`, of het menu in het systeemvak) opent een overzicht van al je servers.
  - De servers staan per omgeving: Productie (rood, met een waarschuwing), Staging, Test en Overig. De omgeving komt uit de naam, bijvoorbeeld `-prd` of `-staging`.
  - Je ziet de servers uit AWS én de servers die je zelf in `~/.ssh/config` hebt gezet.
  - Typ om te zoeken op naam, IP, gebruiker of omgeving. Met de pijltjes kies je een server, `Enter` verbindt. `Shift+Enter` of rechtsklik houdt het venster open.
  - Verbinden opent een tabblad in Windows Terminal, met de omgeving in de titel en een tabkleur.
  - **Windows of WSL**: kies bovenin waar ssh draait. Bij WSL gebruikt het devmenu de `~/.ssh/config`, de sleutels en de shell van WSL (de distro uit `projects.psd1`). De keuze wordt bewaard.
  - **Verversen uit AWS** haalt de draaiende EC2-servers op met de AWS CLI (alleen lezen) en zet ze in `~/.ssh/config.d/aws.conf`, op Windows of in WSL. Zo hebben ssh en [sshm](https://github.com/Gu1llaum-3/sshm) altijd de actuele IP's.
  - Staat een server al met de hand in je `~/.ssh/config`, dan blijft jouw versie staan en slaat de sync hem over.
  - Ontbreekt `Include config.d/*.conf` bovenaan je `~/.ssh/config`, dan zet de sync hem erin. De oude config staat dan in `config.devmenu-bak`.
- **PHP-patches**: de knop **PHP** in het SSH-scherm scant alle servers (alleen lezen) op PHP-versie en klaarstaande patches.
  - Per server zie je de PHP-versie(s), de patch, of sudo zonder wachtwoord werkt, of automatisch patchen aanstaat en of een versie EOL is of geen updates meer krijgt.
  - **Patch geselecteerde** werkt alleen de geïnstalleerde PHP-versies bij (8.3 blijft 8.3), in de volgorde test, acceptatie, productie, en herstart php-fpm. Per server opent een terminalvenster met bovenaan de server en de verbinding; vraagt sudo om een wachtwoord, dan typ je dat daar. Op de server loopt de patch los van je verbinding door.
  - **Automatisch instellen** zet unattended-upgrades aan: elk uur beveiligingspatches, ook uit de PHP-PPA, zonder automatische reboot.
  - Forge-servers en servers zonder werkende sleutel worden overgeslagen. Een onbekende host key vertrouw je met **Host keys vertrouwen**.
  - Meldingen gaan naar Discord: plak de webhook één keer via het berichtknopje rechtsboven.
- **Terminalmenu**: `devmenu.exe cli`.

## Installeren

1. Installeer PowerShell 7: `winget install Microsoft.PowerShell`
2. Download `devmenu.exe` bij de nieuwste [release](../../releases). Je kunt hem overal neerzetten; hij is portable.
3. Start hem. Tip: maak een snelkoppeling met een sneltoets, of koppel hem aan een programmeerbare toets.

Voor **Verversen uit AWS** heb je de AWS CLI op Windows nodig (`winget install Amazon.AWSCLI`), met een ingelogd profiel. Het devmenu vindt hem ook als hij net geïnstalleerd is en het devmenu nog niet opnieuw is gestart.

## Configuratie

Alles van jou staat in `%LOCALAPPDATA%\devmenu\`:

| Bestand | Inhoud |
|---|---|
| `projects.psd1` | Je projecten. De eerste keer staan er twee voorbeelden en een groep in. Bewerk ze via het potlood. |
| `sites.psd1` | Je websites (naam, URL, interval). Het bestand ontstaat bij de eerste keer **Opslaan** in het blok Websites. |
| `notes\` | Je notities als `.md`-bestanden: algemene in de map zelf, die van een project in een submap met de key van het project. |
| `php.psd1` | De Discord-webhook voor PHP-patchmeldingen. Houd dit bestand privé. |
| `ssh-sync.psd1` | AWS-profielen, regio's, de loginnaam per server en welke sleutel bij welk key pair hoort. |
| `window.json` | Positie van het venster, het thema, de tekstgrootte, het gekozen tabje, of het devmenu met Windows mee start en waar ssh draait (`SshHost`: `win` of `wsl`). |
| `logs\` | Het log per project, en `php.log` met alle PHP-patches en -scans. |
| `webview2\` | Gegevens van de editor in het notitievenster (cache). |

De exe pakt zijn scripts uit naar `%LOCALAPPDATA%\devmenu\app\`. Een nieuwe versie ruimt de oude versie zelf op.

## Ontwikkelen

```powershell
pwsh ./src/devmenu.ps1 gui      # popup direct vanuit de bron (mee opstarten werkt alleen vanuit de exe)
./build.ps1                     # bouwt dist\devmenu.exe (gebruikt csc.exe van Windows, geen SDK nodig)
```

De notitie-editor staat kant-en-klaar in `src/notes/notes-lib.js` en `notes-lib.css` (Toast UI Editor 3.2.3, Prism 1.30.0), de WebView2-DLL's in `src/lib/webview2/` (1.0.4370.26). Bijwerken van de editor: pas de versies aan in `tools/notes-bundle/package.json` en draai `tools/notes-bundle/build.ps1` (heeft Node.js nodig). De build van de exe gebruikt alleen wat in `src/` staat.

Een release met een tag als `1.00.00` laat GitHub Actions `devmenu.exe` bouwen en aan de release hangen.
