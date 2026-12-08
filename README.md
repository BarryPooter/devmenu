# Devmenu

Een klein menu om je lokale dev-omgevingen te starten, te stoppen en te openen. De projecten kunnen op Windows of in WSL draaien. Het werkt alleen op Windows.

## Wat het doet

- **Popup** met een kaartje per project:
  - een statuslampje: draait, deels/poort bezet of uit. Een draaiend project met een URL krijgt ook een HTTP-check: een 5xx-fout of geen antwoord binnen 3 seconden maakt het lampje "deels";
  - een start/stop-knop en een openknop;
  - CPU- en geheugengebruik;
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
  - `Esc` of het kruisje verbergt het venster; **Afsluiten** in het menu van het icoon stopt het echt.
  - Via dat menu start of stop je ook projecten en groepen.
  - Het start standaard mee met Windows. Dat zet je uit met **Met Windows opstarten** in hetzelfde menu.
- **Meldingen**: je krijgt een melding als een project vanzelf stopt, of als het 60 seconden na de start nog niet bereikbaar is. Een klik op de melding opent het log van dat project.
- **Groepen als tabjes**: **Alle** plus een tabje per groep, bijvoorbeeld api + frontend. Een project mag in meerdere groepen.
  - **Groep starten** start de projecten op volgorde: na elk project wacht het devmenu tot de hoofdpoort luistert (maximaal 90 seconden). Stoppen gaat in omgekeerde volgorde.
  - Een project zet je in een groep via het rechtsklikmenu (**Groepen**) of in de editor, onder **Groepen**. Daar maak je ook nieuwe groepen.
- **Zoeken**: met `/` of `Ctrl+K` filter je op naam, key of branch. `Enter` start of stopt de eerste treffer.
- **Toetsen**: `1`-`9` starten of stoppen een project.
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
- **Bijwerken**: het devmenu kijkt bij het starten en elke 6 uur of er een nieuwe release is. Is die er, dan klik je op **Bijwerken naar …** onderin. De nieuwe exe wordt gecontroleerd (controlegetal en versie) en het devmenu herstart vanzelf.
- **Scherp op elk scherm**: het devmenu schaalt mee met de schaal van het scherm waarop het staat, ook als je het naar een ander scherm sleept.
- **Thema's**: alle 13 thema's uit de KM-huisstijl, met Keukenmagazijn Light als standaard, en de tekstgrootte Klein, Normaal of Groot. Ze staan achter de paletknop.
- **SSH-servers syncen**:
  - haalt de draaiende EC2-servers op met de AWS CLI (alleen lezen) en zet ze in `~/.ssh/config.d/aws.conf`;
  - ssh en [sshm](https://github.com/Gu1llaum-3/sshm) hebben zo altijd de actuele IP's.
- **Terminalmenu**: `devmenu.exe cli`.

## Installeren

1. Installeer PowerShell 7: `winget install Microsoft.PowerShell`
2. Download `devmenu.exe` bij de nieuwste [release](../../releases). Je kunt hem overal neerzetten; hij is portable.
3. Start hem. Tip: maak een snelkoppeling met een sneltoets, of koppel hem aan een programmeerbare toets.

Voor de SSH-sync heb je ook de AWS CLI nodig (`winget install Amazon.AWSCLI`), met een ingelogd profiel. Zet daarnaast `Include config.d/*.conf` bovenaan je `~/.ssh/config`.

## Configuratie

Alles van jou staat in `%LOCALAPPDATA%\devmenu\`:

| Bestand | Inhoud |
|---|---|
| `projects.psd1` | Je projecten. De eerste keer staan er twee voorbeelden en een groep in. Bewerk ze via het potlood. |
| `ssh-sync.psd1` | AWS-profielen, regio's, de loginnaam per server en welke sleutel bij welk key pair hoort. |
| `window.json` | Positie van het venster, het thema, de tekstgrootte, het gekozen tabje en of het devmenu met Windows mee start. |
| `logs\` | Het log per project. |

De exe pakt zijn scripts uit naar `%LOCALAPPDATA%\devmenu\app\`. Een nieuwe versie ruimt de oude versie zelf op.

## Ontwikkelen

```powershell
pwsh ./src/devmenu.ps1 gui      # popup direct vanuit de bron (mee opstarten werkt alleen vanuit de exe)
./build.ps1                     # bouwt dist\devmenu.exe (gebruikt csc.exe van Windows, geen SDK nodig)
```

Een release met een tag als `1.00.00` laat GitHub Actions `devmenu.exe` bouwen en aan de release hangen.
