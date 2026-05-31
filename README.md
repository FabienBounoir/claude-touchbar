<div align="center">

# Claude Touch Bar

**Voir l'état de toutes tes sessions Claude Code en un coup d'œil — dans la Touch Bar.**

Chaque session devient une pastille colorée : couleur + icône selon l'état, clignotement quand Claude t'attend, et **un clic ramène la fenêtre _et l'onglet exact_** du terminal concerné.

<br/>

<img src="Resources/touchbar.png" width="100%" alt="La Touch Bar montrant plusieurs sessions Claude Code" />

<br/><br/>

<img src="Resources/settings.png" width="360" alt="La fenêtre de Préférences native" />

</div>

---

## ✨ Fonctionnalités

- 🎨 **Une pastille par session**, triée *« ce qui t'attend d'abord »* : demandes d'autorisation / questions → terminé → en cours → inactif.
- 🔔 **Clignotement** des sessions qui réclament ton attention (configurable).
- 👆 **Clic = focus de l'onglet exact** (pas seulement la fenêtre) — gère Terminal.app et iTerm2, et restaure même une fenêtre réduite.
- 📜 **Liste défilante** (NSScrubber) : autant de sessions que tu veux, plus un **mode compact** (icône seule) pour en caser plus.
- 🤖 **Icône de barre de menus dynamique** : passe en `🔴 N` quand N sessions t'attendent, et son menu liste toutes les sessions (clic pour focus — pratique sur un Mac **sans** Touch Bar).
- ⚙️ **Fenêtre de Préférences native** : emoji (avec palette macOS), symbole SF, couleur et clignotement **par état**, plus vitesse, tri, mode compact et délai d'inactivité. Tout s'applique **en direct**.
- 🪝 **Zéro parsing de terminal** : l'état vient des **hooks** de Claude Code, donc fiable.

## 🔧 Comment ça marche

Plutôt que d'intercepter le binaire `claude` et de lire sa sortie (fragile — c'est une UI plein écran), on s'appuie sur les **hooks** de Claude Code, qui rapportent l'état de façon fiable.

```
Hooks Claude Code ──► claude-session-hook ──► /tmp/claude-sessions/<id>.json
   (settings.json)        (bash + jq)                    │
                                                         │ FSEvents
                                                         ▼
                                            ClaudeTouchBar.app (Swift)
                                       rend la Touch Bar · focus les onglets
```

| Composant | Rôle |
|---|---|
| `hooks/claude-session-hook.sh` | Sur chaque évènement de hook, écrit un fichier JSON par session. |
| `Sources/GetFrontmostWindow` | Petit binaire qui imprime la fenêtre au premier plan en JSON (sans aucune permission). |
| `Sources/ClaudeTouchBar` | L'agent en barre de menus : surveille `/tmp/claude-sessions`, rend la Touch Bar, focus les onglets. |
| `Sources/DFRSupport` | Pont Objective-C vers l'API privée de la Touch Bar (affichage système). |

### États

| État | Défaut | Couleur | Déclencheur (hook) |
|---|---|---|---|
| `starting` | 🔄 | gris | `SessionStart` |
| `thinking` | 🤔 | orange | `UserPromptSubmit`, `PostToolUse` |
| `tool_running` | ⚙️ | orange | `PreToolUse` (tâche = nom de l'outil) |
| `done` | ✅ | vert | `Stop` / `SubagentStop` (tour terminé) |
| `waiting_input` | 💬 | bleu | `Notification` (Claude t'attend) |
| `waiting_approval` | ❓ | jaune | `Notification` (demande de permission) |
| `error` | ❌ | rouge | `Notification` (error/failed) |
| `idle` | 💤 | gris | auto après `idleAfterSeconds` sans activité |

Le fichier de session est supprimé sur `SessionEnd`, et l'app retire les sessions dont le terminal est mort (donc rien ne traîne après un crash).

## ✅ Prérequis

- macOS 13+ (la Touch Bar marche sur 13–15 ; sur un Mac sans Touch Bar, l'app reste utile via la barre de menus).
- La toolchain **Swift / Xcode** (`swift build`) et **`jq`**.
- **Claude Code** installé.

## 🚀 Installation

```bash
cd claude-touch-bar
./install.sh
```

L'installeur :
1. compile le paquet Swift (`swift build -c release`) ;
2. installe `get-frontmost-window-info` et `claude-session-hook` dans `~/.local/bin` ;
3. **fusionne** les hooks dans `~/.claude/settings.json` (une sauvegarde `.bak` horodatée est gardée ; relancer ne crée pas de doublons) ;
4. empaquette `~/Applications/ClaudeTouchBar.app`, le signe ad-hoc et le lance.

Ensuite :

- **Accorde l'Accessibilité** si demandé (Réglages Système ▸ Confidentialité et sécurité ▸ Accessibilité → activer *ClaudeTouchBar*). Sert au focus de fenêtre.
- **Autorise l'Automation** au premier clic sur une pastille (« ClaudeTouchBar souhaite contrôler Terminal » → Autoriser). C'est ce qui permet le **changement d'onglet**.
- **Ouvre une nouvelle session Claude Code** — les hooks ne s'attachent qu'aux sessions démarrées après l'installation.

## ⚙️ Configuration

Le plus simple : **🤖 ▸ Préférences…** (capture ci-dessus). Par état tu choisis un **emoji** (bouton 😀 = palette macOS), un **symbole SF**, une **couleur** et le **clignotement** ; plus les réglages globaux. Tout s'applique en direct.

Tout est stocké dans `~/.config/claude-touchbar/config.json` (créé au premier lancement), éditable à la main et **rechargé à chaud** :

```json
{
  "blinkEnabled": true,          // interrupteur global du clignotement
  "blinkIntervalSeconds": 0.6,   // période de pulsation
  "blinkDimAlpha": 0.12,         // opacité au creux de la pulsation
  "baseAlpha": 0.35,             // opacité normale du fond
  "compact": false,              // n'afficher que l'icône (sans le nom)
  "sort": "attention",           // "attention" | "recent" | "name"
  "idleAfterSeconds": 600,       // une session figée passe en idle (0 = jamais)
  "states": {
    "waiting_input":    { "icon": "💬", "symbol": "",         "color": "#0A84FF", "blink": true },
    "waiting_approval": { "icon": "❓", "symbol": "bell.fill", "color": "#FFD60A", "blink": true },
    "tool_running":     { "icon": "⚙️", "symbol": "",         "color": "#FF9F0A", "blink": false }
    // … une entrée par état
  }
}
```

Par état : **`icon`** (emoji), **`symbol`** (nom d'un [SF Symbol](https://developer.apple.com/sf-symbols/) optionnel, prioritaire sur l'emoji), **`color`** (`#RRGGBB[AA]`), **`blink`**.

## 🗑 Désinstallation

```bash
# restaurer la sauvegarde des réglages la plus récente
ls -t ~/.claude/settings.json.bak.* | head -1 | xargs -I{} cp {} ~/.claude/settings.json
rm -f ~/.local/bin/get-frontmost-window-info ~/.local/bin/claude-session-hook
rm -rf ~/Applications/ClaudeTouchBar.app /tmp/claude-sessions ~/.config/claude-touchbar
```
(Quitte d'abord l'app via le menu 🤖.)

## ⚠️ Notes

- **APIs privées.** Afficher une Touch Bar sans fenêtre clé utilise des SPI AppKit (`presentSystemModalTouchBar:`, `_AXUIElementGetWindow`) — stables depuis des années mais non documentées.
- **Onglets.** Le focus d'onglet marche sur **Terminal.app** et **iTerm2** (via le `tty`, résolu même si Claude Code détache les hooks). Sur d'autres terminaux, repli sur le focus de fenêtre.
- **Pas signé pour distribution.** App locale, signée ad-hoc, hors sandbox.

## 🗂 Structure

```
claude-touch-bar/
├── README.md
├── install.sh
├── Package.swift
├── hooks/claude-session-hook.sh
├── tools/make-icon.swift              (génère l'icône de l'app)
├── Resources/                         (Info.plist, AppIcon.icns, captures)
└── Sources/
    ├── GetFrontmostWindow/main.swift
    ├── DFRSupport/                    (pont ObjC vers la SPI Touch Bar)
    └── ClaudeTouchBar/
        ├── main.swift · AppDelegate.swift
        ├── SessionMonitor.swift        (watcher FSEvents)
        ├── SessionState.swift          (modèle + tri/idle)
        ├── Config.swift                (réglages + store, hot-reload)
        ├── TouchBarController.swift     (rendu Touch Bar + scroll + clignotement)
        ├── WindowFocuser.swift         (focus onglet/fenêtre)
        ├── PreferencesWindow.swift     (fenêtre de réglages native)
        └── StatusBarItem.swift         (barre de menus)
```
