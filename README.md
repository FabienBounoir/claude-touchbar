<div align="center">

# Claude Touch Bar

**Voir l'état de toutes tes sessions Claude Code en un coup d'œil — dans la Touch Bar.**

Chaque session devient une pastille animée : ce que Claude est en train de faire, depuis combien de temps, et combien de contexte il lui reste. **Un appui ouvre l'onglet exact** du terminal.

<br/>

<img src="Resources/touchbar.png" width="100%" alt="La Touch Bar montrant plusieurs sessions Claude Code" />

<br/><br/>

<img src="Resources/settings.png" width="360" alt="La fenêtre de Préférences native" />

</div>

---

## ✨ Fonctionnalités

- **Activité en direct** sur deux lignes : le projet, puis `Écrit Main.swift`, `$ npm test`, `Réfléchit 1:23`, `Autoriser Bash ?`, `Fini en 4:12`… Si deux sessions partagent un dossier, leur nom de session les distingue.
- **Jauge de contexte** en bas de chaque pastille : blanche, orange au-delà de 60 %, rouge au-delà de 85 %.
- **Animations par état** : étoile de Claude qui scintille, outil qui s'agite, secousse quand on t'attend, éclat quand c'est fini. Elles tournent dans Core Animation (0 % de CPU pour l'app) et respectent « Réduire les animations » (le clignotement, lui, se règle dans les Préférences).
- **Ce qui t'attend d'abord** : autorisations et questions → terminé → en cours → inactif. Appuyer sur une pastille arrête son clignotement.
- **Appui = onglet exact** dans Terminal.app et iTerm2. Ailleurs (VS Code, Ghostty…), l'app est ramenée devant.
- **Limites d'usage** : deux jauges, 5 heures et semaine. Un appui affiche l'heure de remise à zéro.
- **Appui long sur une pastille** : ouvrir le projet dans le Finder ou l'éditeur (VS Code, Cursor, Zed), ou interrompre Claude.
- **Mascotte** : elle court quand Claude travaille, lève les bras quand on t'attend, dort quand tout est calme. Et elle saute si tu la touches.
- **Bouton ✻ dans le Control Strip** pour ouvrir ou fermer la barre, rouge quand on t'attend. macOS n'y affiche qu'une seule app tierce à la fois.
- **Barre de menus** : `🔴 N` quand N sessions t'attendent, liste des sessions avec contexte et modèle.
- Sans session, la Touch Bar est rendue à l'app active.

## 🚀 Installation et mise à jour

Prérequis : macOS 13+, Xcode (`swift build`), `jq`, Claude Code.

```bash
./install.sh
```

Relancer la même commande met à jour : l'ancienne version est quittée et remplacée. Les hooks sont fusionnés dans `~/.claude/settings.json` (sauvegarde `.bak` si le fichier change, tes autres hooks sont conservés). L'app s'ajoute aux éléments d'ouverture, ce qui se désactive dans son menu.

Au premier appui sur une pastille, macOS demande d'autoriser le contrôle de Terminal : c'est ce qui permet de changer d'onglet. La question revient après chaque mise à jour, car l'app est signée ad hoc.

« Interrompre » ouvre l'onglet et y envoie Échap (Terminal et iTerm2), ce qui demande l'autorisation **Accessibilité** à la première utilisation.

Les limites d'usage ne sont fournies par Claude Code qu'à sa **barre de statut** : l'installeur en ajoute une (`Opus 5.6 · contexte 12 % · 5 h 42 % · semaine 18 %`), sauf si tu en as déjà une. Elles n'existent que pour les abonnements claude.ai.

## 🔧 Comment ça marche

```
hooks Claude Code ─► claude-session-hook ─► /tmp/claude-sessions/<id>.json ─┐
                                                                            ├─► ClaudeTouchBar.app
Claude Code ─────────────────────────────► ~/.claude/sessions/<pid>.json ───┘
```

- Le **hook** (bash + un seul `jq`, environ 20 ms) donne le détail : outil, question, erreur.
- Le **registre de Claude Code** donne la liste des sessions, leur process, leur nom et leur statut. Il n'est pas documenté ; s'il disparaît, les hooks suffisent.
- Le terminal et l'onglet sont déduits du process `claude` au moment de l'appui.
- Le contexte vient de la dernière réponse dans le transcript, rapportée à la taille de fenêtre du modèle.

| État | Quand |
|---|---|
| `starting` | session ouverte |
| `thinking` | Claude réfléchit ou compacte |
| `tool_running` | un outil tourne |
| `waiting_input` | Claude pose une question |
| `waiting_approval` | autorisation ou plan à valider |
| `done` | tour terminé |
| `error` | erreur d'API, limite d'usage… |
| `idle` | interrompu, ou rien depuis `idleAfterSeconds` |

## ⚙️ Configuration

**🤖 ▸ Préférences…**, appliqué en direct et stocké dans `~/.config/claude-touchbar/config.json` (rechargé à chaud) :

| Clé | Rôle |
|---|---|
| `blinkEnabled`, `blinkIntervalSeconds` | clignotement des alertes et sa vitesse |
| `baseAlpha`, `blinkDimAlpha` | les deux intensités entre lesquelles le fond clignote |
| `compact` | icône seule |
| `fullWidth` | toute la Touch Bar, en masquant luminosité et volume |
| `mascot` | afficher la mascotte |
| `sort` | `attention`, `recent` ou `name` |
| `idleAfterSeconds` | délai avant `idle` (0 = jamais) |
| `states.<état>` | `icon` (emoji, ou `✻` pour l'étoile animée), `symbol` (SF Symbol, prioritaire), `color`, `blink` |

## 🗑 Désinstallation

Décoche « Ouvrir au démarrage » et quitte l'app depuis son menu, puis :

```bash
S=~/.claude/settings.json; cp $S $S.bak
jq '.hooks |= (map_values(map(select(any(.hooks[]; (.command // "") | contains("claude-session-hook")) | not))) | with_entries(select(.value != [])))
    | if (.statusLine.command // "" | contains("claude-touchbar-statusline")) then del(.statusLine) else . end' $S.bak > $S
rm -rf ~/.local/bin/claude-session-hook ~/.local/bin/claude-touchbar-statusline ~/Applications/ClaudeTouchBar.app /tmp/claude-sessions ~/.config/claude-touchbar
```

## ⚠️ Notes

- L'affichage système dans la Touch Bar passe par des API privées d'AppKit, stables depuis des années mais non documentées.
- Tests : `swift test`.
