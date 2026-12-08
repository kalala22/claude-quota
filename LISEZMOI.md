# Claude Quota (macOS)

Une petite app dans la **barre des menus** qui montre ton usage Claude en permanence.

- En haut de l'écran : le % de ta **session 5 h**
- Un clic ouvre un panneau avec :
  - deux anneaux de progression : **session 5 h** et **semaine**
  - le compte à rebours et l'heure de chaque **reset**
  - la **répartition de la semaine** par usage (Claude Code, Chats, Cowork…)
- Actualisation automatique toutes les 5 min (ou bouton ↻)
- Notification sonore d'alerte dès **80 %** (réglable en haut de `ClaudeQuota.swift`)

## Prérequis
- macOS 13 ou plus récent
- Les outils de développement Apple (`xcode-select --install`) pour compiler
- Claude Code installé et connecté avec ton compte Claude (`claude` puis `/login`).
  L'app lit le jeton que Claude Code garde dans le Trousseau macOS : rien n'est stocké ailleurs.

## Installation
```bash
git clone https://github.com/kalala22/claude-quota.git
cd claude-quota
./install.sh
```
L'app est placée dans `~/Applications/Claude Quota.app` et se lance à chaque ouverture de session.
Si macOS demande l'accès au Trousseau : **Toujours autoriser**.

## Sans l'app : un coup d'œil dans le Terminal
`claude-quota.js` fait la même lecture et affiche le résultat en une notification :
```bash
osascript -l JavaScript claude-quota.js --print
```

## Désinstaller
```bash
./uninstall.sh
```

> Note : l'app utilise l'endpoint interne `api.anthropic.com/api/oauth/usage` (celui qu'utilise Claude Code).
> Il n'est pas documenté officiellement et pourrait changer.
