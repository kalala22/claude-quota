# Claude Quota (macOS)

Une petite app dans la **barre des menus** qui montre ton usage Claude en permanence.

- En haut de l'écran : le % de ta **session 5 h** (ou la semaine, les deux, ou le temps avant reset)
- Un clic ouvre un panneau avec :
  - deux anneaux de progression : **session 5 h** et **semaine**
  - le compte à rebours et l'heure de chaque **reset**
  - une **prévision** : « Tu tiendras jusqu'au reset » ou « À ce rythme : 100 % vers 17h20 »
  - la **répartition de la semaine** par usage (Claude Code, Chats, Cowork…)
- Actualisation automatique toutes les 5 min (ou bouton ↻), et juste après chaque reset
- Notifications :
  - quand la session ou la semaine franchit un **seuil** (80 % par défaut)
  - quand ta **session est rechargée**, si tu avais franchi un seuil

## Réglages
Bouton ⚙︎ dans le panneau :
- **Seuils d'alerte** : 50, 70, 80, 90, 95 % (plusieurs au choix, ou aucun)
- **Session rechargée** : activer / désactiver l'alerte
- **Barre des menus** : Session, Semaine, Les deux, ou Reset
- **Lancer à l'ouverture de session** : activer / désactiver

Les notifications passent par l'**Éditeur de script** : autorise-le dans
Réglages Système → Notifications si tu ne les vois pas.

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
