# Voltage

Voltage ist ein Performance-Client mit Luau-Injector für Roblox auf iOS.
Es ist keine eigene App, sondern eine Tweak-Dylib (`Voltage.dylib`), die der
Build prozesshaft in eine unverschlüsselte arm64-Roblox-IPA injiziert, neu
signiert und als fertige `.ipa` verpackt. Der Scripts-Tab spricht mit
**VoltageBridge**, einer lokalen Bridge auf dem PC: ein Roblox-Studio-Plugin
plus Bootstrap-Skripte führen Luau-Code im echten DataModel aus (Client, Server,
Plugin-Kontext).

- **Plattform:** iOS 15+, arm64, kein Jailbreak nötig (Bridge-PC: Python 3.9+, Roblox Studio mit Studio-MCP)
- **Stack:** Theos + Logos (interner Generator), Objective-C/UIKit ohne Storyboard, Python-Bridge, Luau in Studio
- **Build:** vollständig in GitHub Actions (`workflow_dispatch`, Push auf `main`, Tags `v*`)
- **Bundle-ID, Info.plist, Frameworks und Entitlements** der Roblox-IPA bleiben unangetastet

## Features

### Floating Button
- Eigene Overlay-Ebene (`UIWindow`, `UIWindowLevelAlert + 50`) über dem Spiel
- Frei verschiebbar per Drag, rastet am linken oder rechten Bildschirmrand ein
- Position wird normalisiert gespeichert und beim nächsten Start wiederhergestellt
- Halbtransparent im Ruhezustand, deckend bei Interaktion
- Tap öffnet das Panel, langer Druck öffnet Quick-Actions, Doppeltap führt das letzte Script erneut aus
- Hit-Testing ist auf Button, HUD und Panel begrenzt; alle anderen Berührungen gehen an Roblox durch

### Performance-Tab
- **FPS-Unlocker:** 30 / 60 / 90 / 120 / 144 fps, überschreibt `CADisplayLink` (`preferredFramesPerSecond`, `preferredFrameRateRange`)
- **Grafik-Preset** von Low bis Ultra (skaliert `CAMetalLayer.drawableSize`), **Render-Distanz** (128–1024 Studs) und **Texture-Quality** über FastFlags in `Library/Application Support/ClientSettings/ClientAppSettings.json`
- **Blox Fruits Boost:** Ein-Tipp-Profil speziell für Blox Fruits (Qualitätsstufe Niedrig mit ×0,55-Auflösung, Texturen Niedrig, 576 Studs, 60-FPS-Ziel, Auto-Memory-Clean, Netzwerk-Optimierung aus) als lokale Alternative zum Fast Mode im Spiel
- **Netzwerk-Optimierung:** `TCP_NODELAY` (Nagle aus) und Paket-Priorisierung über `socket`/`connect`-Hooks; Request-Timeouts, HTTP-Pipelining und `NSURLSession`-Konfiguration bleiben unverändert
- **Memory-Cleaner:** on-demand und automatisch bei Speicherdruck
- **Live-HUD:** FPS, Frame-Time, RAM, Ping und CPU-Last als schwebendes, verschiebbares Widget (Position wird gespeichert)
- **Auto-Apply:** gespeicherte Config wird beim App-Start angewendet

### Scripts-Tab (Luau-Injector über VoltageBridge)
- Editor mit Monospace-Schrift, Zeilennummern und Copy/Paste-Leiste; Kontext-Dropdown **Plugin / Server / Client**
- **Ausführen** sendet `name`, `context` und `code` per HTTP an die Bridge auf dem PC; die Bridge prüft die Syntax, wählt den Ausführungspfad und streamt die Ausgabe zurück
- Output-Pane mit Kontext-Badge, Quelle (`print`/`warn`/Output/Fehler), Zeitstempel; **Leeren**-Button
- **Verlauf** mit Kontext, Erfolg/Fehler, Dauer und Ausgabe; **Autoexec**-Liste (nur Server/Client), wird bei jedem Play-Start automatisch ausgeführt
- Verbindungsstatus in der Kopfzeile (Online/Offline), Bridge-Adresse per Tap änderbar (Default `http://127.0.0.1:8787`), Long-Poll mit automatischem Reconnect
- Autoexec-Skripte werden an die Bridge synchronisiert; pro Bridge ist die letzte Job-ID bekannt, das Overlay kann sie per Doppeltap/Quick-Action erneut senden
- Die Ausführung passiert **nicht** in der iOS-App: `print(game.PlaceId)`, `Players.LocalPlayer.Name`, Teile in `workspace`, RemoteEvents und Autoexec laufen im echten Studio-Play-Modus

### VoltageBridge (Studio-Plugin + Bridge)

**Dateien**

| Pfad | Aufgabe |
| --- | --- |
| `plugins/VoltageBridge.server.lua` | Studio-Plugin: Toolbar-Button *Bootstrap installieren*, pollt alle 100 ms `/plugin/poll`, führt Plugin-Code per `loadstring`/`load` im Plugin-Kontext aus, meldet das Ergebnis an `/plugin/result` |
| `bootstrap/VoltageBridgeServer.server.lua` | Server-Bootstrap (wird nach `ServerScriptService` kopiert): meldet Play-Session-ID, empfängt Server-Jobs über `/bootstrap/poll` als Fallback ohne MCP, leitet Client-Ready über ein RemoteEvent weiter |
| `bootstrap/VoltageBridgeClient.client.lua` | Client-Bootstrap (wird nach `StarterPlayerScripts` kopiert): feuert beim Play-Start `VoltageBridgeBoot` mit `LocalPlayer.Name` an den Server, damit Client-Autoexec und die Bridge den Play-Start sehen |
| `bridge/voltage_bridge.py` | Lokale HTTP-Bridge (`0.0.0.0:8787`): `/health`, `/api/events`, `/api/execute`, `/api/autoexec`, `/plugin/*`, `/bootstrap/*`, `/install/*`; Job-Queue, Timeouts, Autoexec-Trigger, Play-Watcher |
| `bridge/voltage_mcp.py` | Client für das offizielle Roblox-Studio-MCP (stdio-JSON-RPC): startet `StudioMCP` (macOS) bzw. `mcp.bat` (Windows), ruft `execute_luau` mit `datamodel_type` `Client`/`Server`/`Edit` sowie `get_studio_state`, `start_stop_play`, `get_console_output`, `list_roblox_studios` auf |
| `bridge/voltage_syntax.py` | Konservativer Syntaxcheck vor dem Senden (Klammern, Strings, Langstrings, Kommentare, Block-Balance) |
| `bridge/shim.lua` | Wrapper um jeden Job: `print`/`warn`-Capture, Traceback, Shims für `getgenv`, `getrenv`, `identifyexecutor`, `getexecutorname`, `gethui`, `isstudio`, `loadstring`, `load`, `request`/`http_request`/`syn.request`, `game:HttpGet`/`HttpPost`, `typeof` |
| `Scripts/build_plugin.py` | baut `build/VoltageBridge.rbxmx` aus dem Plugin-Quelltext (mit Roundtrip-Prüfung) |

**Ausführungspfade**

| Kontext | Primärer Pfad | Fallback |
| --- | --- | --- |
| `plugin` | Studio-Plugin pollt `/plugin/poll`, führt per `loadstring`/`load` im Plugin-Kontext aus | Studio-MCP `execute_luau` mit `datamodel_type = Edit` |
| `server` | Studio-MCP `execute_luau` mit `datamodel_type = Server` im laufenden Play-Modus | Server-Bootstrap über `/bootstrap/poll` (nur mit `ServerScriptService.LoadStringEnabled = true`) |
| `client` | Studio-MCP `execute_luau` mit `datamodel_type = Client` — echtes `LocalPlayer`, echte Remotes, echter Server | keiner: Roblox sperrt `loadstring` auf dem Client, auch für Plugins. Der Client-Bootstrap liefert nur das Play-Start-Signal für Autoexec |

**Wichtig:** Roblox erlaubt `loadstring` im Plugin-Edit-Kontext und (mit `LoadStringEnabled`) auf dem Server, aber **nicht auf dem Client**. Deshalb laufen Client- und Server-Jobs über das offizielle Roblox-Studio-MCP (`execute_luau`), das Roblox selbst für genau diesen Zweck bereitstellt. Das Plugin bleibt der Host für den Plugin-Kontext und der Installer für die Bootstrap-Skripte. Der Client-Bootstrap im `LocalPlayer` kann Code nicht selbst laden, er meldet nur den Play-Start. Studio-MCP muss in Studio aktiviert sein (*Assistant → … → Manage MCP Servers → Enable Studio as MCP server*).

**Ausgabe und Fehler**

- Jeder Job wird in `bridge/shim.lua` gewrappt: Ausgabezeilen kommen als `OUT\t…` (bzw. `WARN\t…`, `ERROR\t…`) zwischen `__VOLTAGE_BEGIN__` und `__VOLTAGE_END__` zurück; die Bridge zerlegt das in Output-Events mit `level` (`out`, `warn`, `error`, `return`, `info`).
- Syntaxfehler werden vor dem Senden abgelehnt (HTTP 422 mit `message`, `line`, `column`); Timeouts (Default 30 s, per Request `timeout_ms`, Maximum 120 s) beenden den Job mit `Timeout nach … s`; ein laufender Job blockiert keine neuen Jobs.
- RemoteEvent mit falschem Argumenttyp: der Fehler kommt als `ERROR`-Zeile mit Traceback im Output an, z. B. `Unable to cast value to Object`.
- Infinite Yield und andere Executor-Skripte: `getgenv`, `identifyexecutor`, `syn.request`, `game:HttpGet` usw. sind im Shim vorhanden. `loadstring(game:HttpGet(url))()` funktioniert im Client-Kontext nicht, weil Roblox `loadstring` dort sperrt — der Loader muss im Client ohne `loadstring` auskommen oder im Server-/Plugin-Kontext laufen.

**Endpunkte der Bridge**

| Methode & Pfad | Zweck |
| --- | --- |
| `GET /health` | Status: `mcp`, `plugin`, `bootstrap`, `autoexec`, `queues`, `seq`; die App zeigt damit Online/Offline |
| `GET /api/events?since=<seq>&wait=<sek>` | Long-Poll der Event-Liste (Job gestartet/beendet, Plugin verbunden, Play-Start, Autoexec); Basis für Reconnect, `reset: true` wenn `since` zu alt ist |
| `POST /api/execute` | `{"name", "code", "context", "timeout_ms"}` → `202 {"job_id"}` oder `422 {"error": {"message", "line", "column"}}` |
| `GET/PUT /api/autoexec` | Autoexec-Liste lesen/ersetzen (`{"scripts": [{"id", "name", "context", "code"}]}`), persistiert in `~/.voltagebridge/autoexec.json`; nur `server`/`client`, max. 40 Einträge |
| `GET /plugin/poll`, `POST /plugin/result` | Plugin-Long-Poll (100 ms) und Ergebnis |
| `GET /bootstrap/poll`, `POST /bootstrap/result` | Server-Bootstrap-Fallback und Client-Ready-Signal |
| `GET /install/plugin`, `/install/bootstrap/server`, `/install/bootstrap/client`, `/install/shim` | Quelltext für Plugin-Installer |

**Autoexec**

- Autoexec-Skripte (Kontext `server` oder `client`) werden von der App per `PUT /api/autoexec` an die Bridge geschickt und dort gespeichert.
- Beim Play-Start (Client-Bootstrap feuert `VoltageBridgeBoot` oder der MCP-Play-Watcher erkennt `Play` im Studio-State) startet die Bridge alle Autoexec-Jobs im passenden Kontext. Client-Jobs werden nach dem Ready-Signal erneut versucht, falls der Client noch nicht bereit war.

### Browser-Tab
- Eingebauter Browser (`WKWebView`) im Panel, startet auf Google (`https://www.google.com`)
- Adressleiste für URLs und Suchbegriffe (Suchbegriffe gehen an Google), Zurück/Vorwärts und Neu laden
- Nur `http`/`https`; der Browser läuft in der Voltage-Oberfläche über dem Spiel und greift nicht in Roblox ein
- Hinweis: Google kann Anmeldungen in eingebetteten Browsern blockieren

### Einstellungen
- Akzentfarbe (Standard `#D7FF3F`), Overlay-Größe (44–84 pt), HUD an/aus, Auto-Apply, Log-Level
- Overlay-Position zurücksetzen, Einstellungen zurücksetzen (Scripts, Verlauf und Favoriten bleiben erhalten)
- Info-Karte mit Name, Version und Build-Nummer

## Architektur

```
Voltage/
├── .github/workflows/build.yml    CI: quality → dylib → ipa (+ Release)
├── .github/workflows/icons.yml    AppIcon.appiconset neu generieren und committen
├── .github/workflows/retry-macos.yml  Build nach fehlendem macOS-Runner erneut starten
├── roblox-ipa.json                gepinnte Roblox-Basis: Version, URL, SHA-256
├── Tweak/
│   ├── Makefile                   Theos (TWEAK_NAME = Voltage, arm64, iOS 15+)
│   ├── Voltage.xm                 Logos-Hooks: CADisplayLink, CAMetalLayer
│   ├── Tweak.h                    Versionsmakros, VLTFullVersionString()
│   ├── Core/                      VLTLogger, VLTConfig, VLTBootstrap (Start, Attach)
│   ├── Engine/                    VLTPerformanceEngine, VLTBridgeClient (HTTP/Long-Poll), VLTScriptStore (History/Autoexec)
│   ├── UI/                        Theme, Haptik, Toast, Komponenten, HUD, Editor, Tabs, Panel, Overlay
│   └── Vendor/fishhook/           vendored fishhook (BSD-Lizenz) für socket/connect-Hooks
├── bridge/                        voltage_bridge.py, voltage_mcp.py, voltage_syntax.py, shim.lua
├── plugins/VoltageBridge.server.lua   Studio-Plugin (Installer + Plugin-Kontext-Host)
├── bootstrap/                     VoltageBridgeServer.server.lua, VoltageBridgeClient.client.lua
├── Resources/AppIcon.appiconset/  13 PNG-Größen (20–1024 px) + Contents.json
├── Scripts/                       build, fetch-ipa, inject, sign, package, changelog, ci-meta, build_plugin.py
│   └── tools/                     inspect_macho, package_ipa, verify_ipa, roblox_source, generate_icon
├── Tests/                         Tool-Unit-Tests, Pipeline-Tests mit Mach-O-Stubs, Bridge-/MCP-Tests (Fake-Studio-MCP)
└── README.md
```

### Injection-Pipeline

1. **`fetch-ipa.sh`** besorgt die Roblox-IPA aus `roblox-ipa.json` (Version, URL, SHA-256) oder einer optionalen Workflow-Eingabe `roblox_ipa_url` und prüft Größe, SHA-256 (falls gesetzt), erwartete Roblox-Version, genau ein `Payload/*.app` und `CFBundleIdentifier = com.roblox.robloxmobile`.
2. **`inject.sh`** entpackt, prüft über `inspect_macho.py`, dass das Binary arm64, unverschlüsselt (kein FairPlay-`cryptid`) und noch nicht gepatcht ist, extrahiert die Original-Entitlements mit `ldid -e`, kopiert `Voltage.dylib` nach `Frameworks/` und hängt `LC_LOAD_DYLIB` (`@executable_path/Frameworks/Voltage.dylib`) mit `insert_dylib --inplace --strip-codesig` an. `Info.plist` bleibt bytegleich.
3. **`sign.sh`** signiert:
   - mit `VOLTAGE_P12`, `VOLTAGE_PROFILE` und optional `VOLTAGE_P12_PASSWORD`: **zsign** (signed-Modus, für AltStore/Sideloadly), oder
   - ohne Signatur-Secrets: **ldid -S** mit den Original-Entitlements (ad-hoc, für TrollStore; AltStore/Sideloadly signieren beim Installieren neu).
4. **`verify_ipa.py`** prüft nach dem Verpacken Bundle-ID, Dylib-Load-Command, `Frameworks/Voltage.dylib`, Info.plist-Hash und dass das Binary unverschlüsselt ist.

### VoltageBridge starten (5 Schritte)

1. **Bridge starten** (PC mit Roblox Studio, Python 3.9+): `python3 bridge/voltage_bridge.py` — sie sucht `StudioMCP` automatisch (macOS: `/Applications/RobloxStudio.app/Contents/MacOS/StudioMCP`, Windows: `%LOCALAPPDATA%\Roblox\mcp.bat`; sonst `--studio-mcp <pfad>`). Studio: *Assistant → … → Manage MCP Servers → Enable Studio as MCP server* einschalten und im Place *Home → Game Settings → Security → Allow HTTP Requests* aktivieren.
2. **Plugin bauen und installieren:** `python3 Scripts/build_plugin.py` erzeugt `build/VoltageBridge.rbxmx`; die Datei in den Studio-Plugins-Ordner kopieren (*Plugins → Plugins Folder*) und Studio neu starten. In der Toolbar erscheint **VoltageBridge**.
3. **Bootstrap installieren:** In Studio auf **VoltageBridge → Bootstrap installieren** klicken. Das Plugin lädt `VoltageBridgeServer.server.lua` nach `ServerScriptService` und `VoltageBridgeClient.client.lua` nach `StarterPlayerScripts`. Für den Server-Fallback ohne MCP zusätzlich in `ServerScriptService` die Eigenschaft `LoadStringEnabled` aktivieren (nicht per Skript setzbar) und das Place speichern.
4. **Voltage verbinden:** Im iPhone-Tab **Scripts** oben auf die Statuszeile tippen und `http://<PC-IP>:8787` eintragen (gleiches WLAN; Windows-Firewall: Python im privaten Netz erlauben; iOS fragt ggf. nach lokaler Netzwerkfreigabe). Die Zeile zeigt **Online**, sobald `/health` erreichbar ist; die App pollt `/api/events` automatisch neu (Reconnect).
5. **Ausführen:** Kontext wählen (`Plugin`/`Server`/`Client`), Code einfügen, **Ausführen**. Für Autoexec: Kontext `Server` oder `Client` wählen, Namen setzen, **Auto** antippen; die Liste wird an die Bridge synchronisiert und läuft bei jedem Play-Start (Studio: Play drücken).

### Scripts-Tab / Bridge im Detail

**Kontexte und Ausführung**

| Kontext | Ausführung | Voraussetzung |
| --- | --- | --- |
| `plugin` | `loadstring`/`load` im Studio-Plugin (Edit-Kontext), gesteuert über `/plugin/poll` | Plugin installiert, HttpEnabled |
| `server` | Studio-MCP `execute_luau` mit `datamodel_type = Server` im Play-Modus; Fallback Server-Bootstrap | Studio-MCP aktiv; Fallback braucht `LoadStringEnabled` |
| `client` | Studio-MCP `execute_luau` mit `datamodel_type = Client` im Play-Modus (echter `LocalPlayer`) | Studio-MCP aktiv, Play läuft; `loadstring` ist auf dem Client gesperrt |

**Bridge-Optionen und Persistenz**

- Die Bridge lauscht standardmäßig auf `0.0.0.0:8787`, damit das iPhone sie im WLAN erreicht (`--host`, `--port`; für reines localhost `--host 127.0.0.1`). Weitere Optionen: `--data-dir`, `--studio-mcp`, `--no-mcp`, `--verbose`.
- Autoexec liegt in `~/.voltagebridge/autoexec.json` (bzw. `--data-dir`); die App schickt die Autoexec-Liste bei jeder Verbindung per `PUT /api/autoexec`.
- Die App speichert die Bridge-URL in `NSUserDefaults` (`Voltage.BridgeURL`), History und Scripts weiter unter `Application Support/Voltage`.

**Shims (`bridge/shim.lua`)**

| Name | Verhalten |
| --- | --- |
| `print(...)`, `warn(...)` | Capture als `OUT`/`WARN`-Zeilen, zusätzlich Original-`print`/`warn` |
| `getgenv()`, `getrenv()` | gemeinsame persistente Tabelle des jeweiligen VM-Kontexts (überlebt Jobs in derselben VM) |
| `identifyexecutor()`, `getexecutorname()` | `"VoltageBridge"`, `"1.0.0"` |
| `gethui()` | `game:GetService("CoreGui")`, Fallback `LocalPlayer.PlayerGui` |
| `isstudio()` | `true` |
| `loadstring`/`load` | Original-Compiler, sofern vorhanden; sonst Fehler `loadstring ist in diesem Kontext nicht verfuegbar (Client-Kontext: loadstring ist gesperrt)` |
| `request`, `http_request`, `syn.request` | `HttpService:RequestAsync` mit `Url`/`Method`/`Headers`/`Body` |
| `game:HttpGet(url)`, `game:HttpGetAsync(url)`, `game:HttpPost(url, body)`, `game:HttpPostAsync(url, body)` | `HttpService:GetAsync`/`RequestAsync` |
| `typeof` | Original, mit `Instance`-Erkennung für den `game`-Proxy |

## CI-Workflow

`.github/workflows/build.yml` hat drei Jobs:

| Job | Runner | Inhalt |
| --- | --- | --- |
| `quality` | `ubuntu-latest` | `bash -n` für alle Skripte, `py_compile` (Scripts, Bridge, Tests), Tool-Unit-Tests inkl. `.rbxmx`-Builder, Pipeline-Tests (`fetch → inject → sign → package` mit Mach-O-Stubs), Bridge-/MCP-Tests gegen einen Fake-Studio-MCP, Plugin-Paket-Build |
| `dylib` | `macos-15` | Toolchain installieren, `Scripts/build.sh` (Theos, arm64), Mach-O-Prüfung (Dylib, arm64, keine Jailbreak-Abhängigkeiten), Dylib-Artefakt |
| `ipa` | `macos-15` | Dylib-Artefakt laden, Roblox-IPA besorgen, injizieren, Secrets dekodieren, signieren, Changelog, IPA-Artefakt, optional GitHub-Release |

Zusätzlich startet `.github/workflows/retry-macos.yml` (Trigger `workflow_run`) einen fehlgeschlagenen Build automatisch neu, wenn ein macOS-Job mangels Runner nie gestartet ist (Details unter [Troubleshooting](#troubleshooting)).

### Trigger und Inputs (`workflow_dispatch`)

| Input | Typ | Bedeutung |
| --- | --- | --- |
| `roblox_ipa_url` | string | Direkte URL (http/https) zu einer unverschlüsselten arm64-Roblox-IPA für einen Einzel-Build. Leer = gepinnte Quelle aus `roblox-ipa.json`. |
| `roblox_ipa_sha256` | string | SHA-256 für eine abweichende `roblox_ipa_url`. Leer = SHA aus `roblox-ipa.json` (bei gleicher URL) bzw. keine Prüfung. |
| `version` | string | Voltage-Version ohne führendes `v`. Leer = Tag `v…` oder `1.0.0`. |
| `build_number` | string | Build-Nummer. Leer = `GITHUB_RUN_NUMBER`. |
| `release` | boolean | Veröffentlicht ein GitHub-Release mit Tag `v<version>`. |
| `skip_ipa` | boolean | Nur `quality` + `dylib` bauen (IPA-/Signier-/Release-Schritte überspringen). |

Push auf `main` startet `quality` + `dylib` (IPA-Job wird übersprungen). Push eines Tags `v*` startet alle drei Jobs und veröffentlicht ein Release.

### Roblox-Basis und Secrets

Die verwendete Roblox-IPA ist im Repository gepinnt: `roblox-ipa.json` enthält Version, URL und SHA-256. Ein Build ohne `roblox_ipa_url` nutzt immer diesen Stand; Repository-Variablen oder Secrets für die Roblox-IPA werden nicht verwendet. Für ein Roblox-Update die neue Version, URL und SHA-256 in `roblox-ipa.json` eintragen und committen. `fetch-ipa.sh` prüft danach SHA-256 und Version der geladenen IPA gegen die Pin-Datei.

| Name | Art | Pflicht | Inhalt |
| --- | --- | --- | --- |
| `VOLTAGE_P12_BASE64` | Secret | für signierte IPA | Base64 der `.p12`-Signaturidentität (Apple Development/Distribution) |
| `VOLTAGE_PROVISIONING_PROFILE_BASE64` | Secret | für signierte IPA | Base64 des `.mobileprovision`-Profils |
| `VOLTAGE_P12_PASSWORD` | Secret | optional | Passwort der `.p12` (leer, wenn keins gesetzt ist) |

Secrets als Base64 anlegen (macOS/Linux):

```bash
base64 -i VoltageCert.p12 | tr -d '\n' | pbcopy          # macOS → VOLTAGE_P12_BASE64
base64 -w0 Voltage.mobileprovision                      # Linux → VOLTAGE_PROVISIONING_PROFILE_BASE64
```

Ohne `VOLTAGE_P12_BASE64` und `VOLTAGE_PROVISIONING_PROFILE_BASE64` baut die CI eine ad-hoc signierte IPA (`ldid -S` mit den Original-Entitlements). Sind nur einzelne der beiden Secrets gesetzt, bricht der Job mit einer klaren Meldung ab. Signatur-Secrets und Roblox-IPA werden am Ende des Jobs immer gelöscht (`if: always()`).

### Versionierung, Changelog, Release

- `Scripts/ci-meta.sh` leitet `version`, `build_number`, `tag`, `publish_release` und `source_date_epoch` aus Inputs, Tag und Commit ab.
- `Scripts/changelog.sh` erzeugt die Release-Notes aus den konventionellen Commits seit dem vorherigen Tag. Die Notizen nennen die Roblox-Basis (Version, URL, SHA-256) aus `roblox-ipa.json` bzw. der tatsächlich verwendeten IPA und listen nur die IPA-Dateien, die im Build wirklich entstanden sind (`…-signed.ipa` nur mit Signatur-Secrets, sonst `…-adhoc.ipa`).
- **Release per Tag:**

  ```bash
  git tag -a v1.0.0 -m "Voltage 1.0.0"
  git push origin v1.0.0
  ```

  Der Tag-Push baut Dylib + IPA und legt das GitHub-Release `v1.0.0` mit IPA, `.sha256`, Release-Notes und Build-Info an.

- **Release per Dispatch:** Workflow mit `version=1.1.0` und `release=true` starten. Existiert der Tag noch nicht, wird das Release an den aktuellen Commit gebunden; existiert es, werden die Dateien ergänzt (`gh release upload --clobber`).

### Deterministischer Build

- Feste Pins in `Scripts/install-tools-macos.sh`: Theos `90af1a6c481f59c42fe2c8ea5a69dcc7a26d197a`, iPhoneOS-16.5-SDK (`SHA256 5e0fd3f0…`), zsign `v1.1.3` (`SHA256 2790ec58…`), `insert_dylib`-Quelle (`SHA256 bdd1b434…`).
- `SOURCE_DATE_EPOCH` = Commit-Zeit, `ZERO_AR_DATE=1`, `LC_ALL=C` beim Dylib-Build.
- `package_ipa.py` schreibt Einträge sortiert mit festen Zeitstempeln, Rechten und ohne Kompressions-Jitter; identischer Input ergibt bytegleiche IPA (im Pipeline-Test geprüft).
- Der Dylib-Build liest ausschließlich gepinnte Quellen; es gibt keine `@latest`-Abhängigkeiten.

### Abweichung von der Vorgabe `macos-14`

Die Vorgabe nennt `macos-14` (arm64). GitHub hat das Image `macos-14` zum 2. November 2026 eingestellt (Ankündigung am 1. Oktober 2026); die Runner stehen nicht mehr zur Verfügung. Die Workflows nutzen deshalb `macos-15`, das bei GitHub Actions für öffentliche Repositories ein arm64-Apple-Silicon-Runner ist (`macos-15-intel` wäre die x64-Variante). `Scripts/install-tools-macos.sh` bricht auf Nicht-Darwin- oder Nicht-arm64-Runnern mit einer klaren Fehlermeldung ab, damit ein falscher Runner nie unbemerkt eine x86_64-Dylib baut.

## Sideloading

Die fertige IPA wird im Workflow-Artefakt `voltage-ipa-<version>-<build>` oder im GitHub-Release veröffentlicht. Das Roblox-Binary selbst wird nicht mitgeliefert; jede IPA enthält die Roblox-Basis, die als Build-Input dient.

### AltStore / Sideloadly (signiert oder neu signiert)

1. IPA aus dem Release herunterladen. Ohne Signatur-Secrets enthält das Release nur `Voltage-<version>-<build>-adhoc.ipa`; mit Signatur-Secrets zusätzlich `…-signed.ipa`.
2. Mit AltStore (AltServer auf Mac/PC) oder Sideloadly auf das iPhone installieren; dort mit der eigenen Apple-ID signieren, falls die IPA ad-hoc signiert ist.
3. Vertrauen der Entwickler-App unter *Einstellungen → Allgemein → VPN & Geräteverwaltung* bestätigen, falls iOS danach fragt.
4. Roblox starten. Beim ersten Start erscheint der Floating Button (Blitz-Symbol) am rechten Rand.

### TrollStore (ad-hoc)

1. `Voltage-<version>-<build>-adhoc.ipa` auf das Gerät bringen.
2. In TrollStore öffnen und installieren (TrollStore übernimmt die permanente Signatur).
3. Roblox starten; der Floating Button erscheint.

Hinweis: Die ad-hoc-Variante ist mit `ldid -S` und den Original-Entitlements von Roblox signiert. Sie ist für TrollStore gedacht; AltStore und Sideloadly signieren sie beim Installieren mit der eigenen Identität neu.

### Bedingungen an die Roblox-IPA

- Entschlüsselte arm64-IPA (z. B. mit einem entschlüsselten Dump des eigenen Geräts erstellt). Die App-Store-IPA ist FairPlay-verschlüsselt und wird von `inject.sh` mit einer klaren Meldung abgelehnt.
- Bundle-ID `com.roblox.robloxmobile`.
- Ungepatcht (kein vorhandenes `Frameworks/Voltage.dylib`).

## Icons

Das Icon-Set liegt in `Resources/AppIcon.appiconset/` (13 PNGs von 20 bis 1024 px plus `Contents.json`). Es wird prozedural und deterministisch von `Scripts/tools/generate_icon.py` erzeugt (Pillow, 64-Farben-Palette, Akzent `#D7FF3F`). Neu erzeugen:

```bash
python3 -m pip install "Pillow==13.0.0"
python3 Scripts/tools/generate_icon.py
```

Alternativ den Workflow **Icons** (`workflow_dispatch`) starten: er generiert das Set, prüft alle 13 Größen und committet Änderungen automatisch.

## Lokale Entwicklung

- **Theos-Build** geht nur auf macOS mit Xcode und arm64 (`Scripts/install-tools-macos.sh`, dann `Scripts/build.sh`).
- **Tool- und Pipeline-Tests** laufen überall:

  ```bash
  python3 -m unittest discover -s Tests/tools -v
  python3 -m unittest discover -s Tests/bridge -v
  bash Tests/shell/test_pipeline.sh
  python3 Scripts/build_plugin.py
  ```

- **Bridge ohne Studio testen:** `Tests/bridge/fake_studio_mcp.py` simuliert den Studio-MCP-Prozess; `Tests/bridge/test_bridge.py` startet die Bridge dagegen und prüft Execute in allen drei Kontexten, Autoexec, Plugin-/Bootstrap-Polling, Syntaxfehler und Konfigurationsfehler.
- **Gegen echtes Studio testen:** Bridge mit `python3 bridge/voltage_bridge.py --verbose` starten, in Studio ein Place mit aktiviertem HttpService öffnen, Play starten und im Scripts-Tab `print(game.PlaceId)` im Client-Kontext senden.
- `Scripts/tools/inspect_macho.py` prüft Mach-O-Dateien (Architektur, Dateityp, FairPlay-Verschlüsselung, Dylib-Load-Commands, verbotene Abhängigkeiten) ohne Xcode.
- `Scripts/tools/verify_ipa.py` prüft eine fertige IPA gegen Bundle-ID, erwarteten Dylib-Pfad und Info.plist-Hash.

## Config-Referenz

Gespeichert in `Application Support/Voltage/config.json` (und `NSUserDefaults`), Defaults:

| Schlüssel | Default | Bereich |
| --- | --- | --- |
| `fpsUnlockEnabled` | `false` | – |
| `fpsCap` | `60` | 30, 60, 90, 120, 144 |
| `graphicsPreset` | `4` (Ultra = keine Overrides) | 0–4 |
| `renderDistance` | `1.0` | 0.0–1.0 |
| `textureQuality` | `3` | 0–3 |
| `networkOptimizationEnabled` | `false` | – |
| `disableNagle`, `prioritizePackets` | `false` | – |
| `autoMemoryClean` | `true` | – |
| `hudEnabled` | `true` | – |
| `hudX`, `hudY` | `0.16`, `0.22` | 0.0–1.0 (normalisiert) |
| `floatingX`, `floatingY` | `0.90`, `0.30` | 0.0–1.0 (normalisiert) |
| `autoApply` | `true` | – |
| `accentHex` | `#D7FF3F` | `#RRGGBB` |
| `overlaySize` | `58` | 44–84 pt |
| `logLevel` | `1` (Info) | 0 Debug – 3 Fehler |

FastFlags werden nur bei `graphicsPreset != 4` geschrieben, nach `Library/Application Support/ClientSettings/ClientAppSettings.json` im Roblox-Container. Bei Preset 4 (Ultra) entfernt Voltage nur die von ihm gesetzten Schlüssel und lässt fremde Einträge unangetastet.

Logs liegen unter `Application Support/Voltage/Voltage.log` und rotieren bei 512 KB.

## Troubleshooting

### macOS-Job bleibt `queued` und wird ohne Schritt abgebrochen

Seit November/Dezember 2026 sind GitHubs gehostete Apple-Silicon-Runner (`macos-15`, `macos-26`, `macos-latest`) knapp. Ein macOS-Job wartet dann bis zu 15 Minuten auf eine Maschine und endet mit `cancelled` oder `failure`, ohne einen einzigen Schritt ausgeführt zu haben (`steps: []`, kein `runner_name`). Das ist kein Fehler im Code.

- `.github/workflows/retry-macos.yml` erkennt genau diesen Fall (ein macOS-Job mit `labels: [macos-15]`, ohne Schritte und ohne Runner) und startet den Build automatisch neu, bis zu 7 Wiederholungen (`run_attempt < 8`). Echte Build-Fehler mit ausgeführten Schritten werden nicht wiederholt.
- Alternativ den Run manuell über *Re-run jobs* neu starten, bis ein Runner zugeteilt wird.
- Der Job `dylib` gibt im Schritt *Show runner architecture* `arm64` aus; der Build bricht auf anderen Architekturen ab, statt eine unbrauchbare Dylib zu erzeugen.

## Rechtshinweis

Voltage wird ohne Roblox-Code und ohne Roblox-IPA ausgeliefert. Roblox ist eine Marke von Roblox Corporation; dieses Projekt steht in keiner Verbindung zu Roblox. Die Nutzung von Modifikationen und das Ausführen fremder Skripte kann gegen die Roblox-Nutzungsbedingungen verstoßen und zu Kontosperren führen. Nutze Voltage nur mit IPA-Dateien, zu deren Änderung du berechtigt bist (z. B. ein entschlüsselter Dump deines eigenen Geräts), und auf eigene Verantwortung.
