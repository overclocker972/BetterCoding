# BetterCoding — suivi de progression

> Mis à jour à la fin de chaque sous-tâche. En cas de coupure, reprendre ici.

**Étape actuelle :** 5 — aperçu des frameworks web (serveur de dev embarqué), pygame, tkinter/PyQt, Streamlit/Flask, SwiftUI
**Sous-tâche en cours :** 5a terminée (serveur de dev) ; suite à faire
**Sous-tâche en cours :** aucune — étape 4 (moniteur de ressources) terminée et livrée
**Dernier fichier modifié :** PROGRESS.md

## Tableau des étapes

| Étape | Statut | Détail |
|---|---|---|
| 1. Squelette, layout, Liquid Glass, fonds | ✅ | Fenêtre, Liquid Glass, fonds image/vidéo, voile, économie, accueil, icône |
| 2. Éditeur + Python embarqué | ✅ | Explorateur, coloration complète, repli, multi-curseurs, minimap · Python 3.13 embarqué (numpy, matplotlib) livré à l’étape 3a |
| 3. Exécution Live | ✅ | Live, processus séparé, délai, mode sûr, ▶ ⌘R, valeurs inline, bac à sable système, processus chauds |
| 4. Moniteur | ✅ | Moteur Mach/IOKit + UI + réglages + 17 tests |
| 5. Apple Intelligence | 🟡 | Détection + conversation de base via FoundationModels |
| 6. Modèles locaux | ⬜ | |
| 7. Musique | ⬜ | |
| 8. Fonctions IDE | 🟡 | Terminal ✅ · LSP, Git, débogueur, palette ⬜ |
| 9. Autres langages, réglages, polish | 🟡 | Réglages 10 sections FR/EN ✅ |
| 10a. Disposition | ✅ | |
| 10b. Aperçu HTML | ✅ | Un seul fichier HTML |
| 10c. Aperçu Python graphique | ✅ | turtle, matplotlib |
| 10d. Lien code ↔ aperçu | ✅ | |
| 10e. Préréglages | ✅ | |

## Étape 1 — sous-tâches

- [x] 1a. Fond image + voile translucide teinté réglable (réglages + 6 dégradés + `WallpaperView`, 5 tests)
- [x] 1b. Fond vidéo en boucle + mode économie (batterie, chaleur, Économie d'énergie, fenêtre inactive, Réduire les animations)
- [x] 1c. Galerie + réglages dans Apparence (dégradés, images et vidéos récentes, voile, flou, économie d'énergie)
- [x] 1d. Onboarding (langage, niveau, fond d'écran) — OnboardingView, bouton « Revoir l'accueil » dans Réglages > Général
- [x] 1e. Fond d'écran : import d'image ou de vidéo dans l'accueil ; copie dans ~/Library/Application Support/BetterCoding/Wallpapers (WallpaperLibrary), copies inutilisées supprimées ; 3 tests
- [x] Logo / icône de l'app — `scripts/make-icon.sh` → `Support/AppIcon.icns`
- [x] Livraison : app sur le disque SATA + push GitHub

## Étape 2 — sous-tâches

- [x] 2a. Explorateur de projets : ouvrir un dossier (⇧⌘O) ou des fichiers (⌘O), arborescence, créer/renommer/corbeille, onglets (fermer ⌥⌘W), enregistrement auto (0,8 s) + ⌘S, projets récents, 5 tests
- [x] 2b. Coloration syntaxique complète : analyseur maison incrémental dans Core (Modules/Core/Syntax) — Python, HTML (+ script/style), CSS, JavaScript, TypeScript, JSON, Swift, C, C++, Java/Kotlin, Rust, Go, shell, Markdown ; chaînes et commentaires multi-lignes ; seules les lignes touchées sont réanalysées ; 14 tests (dont modifications aléatoires comparées à une analyse complète). Tree-sitter abandonné : téléchargement trop lent et un gros paquet par langage.
- [x] 2c. Repli de code : zones calculées par l'indentation (accolades et Python), chevrons dans la marge (▸ replié, ▾ au survol), pastille « ⋯ » cliquable, menu Édition > Repli de code (⌥⌘← / ⌥⌘→, ⌥⇧⌘← / ⌥⇧⌘→) ; le texte replié se déplie tout seul si on le modifie, le sélectionne en partie ou y va par recherche ; 5 tests
- [x] 2d. Multi-curseurs (⌥-clic, ⌘D occurrence suivante, ⇧⌘L toutes, ⌥⌘↑/↓ curseur au-dessus/en dessous, copier/coller par curseur)
- [x] 2e. Minimap : à droite de l'éditeur, couleurs du texte, lignes repliées sautées, cadre de la zone visible ; clic = aller à cet endroit, glisser = défiler ; masquée si l'éditeur est trop étroit ; réglage Éditeur > « Afficher la minimap »
- [x] Livraison : app sur le disque SATA + push GitHub

## Étape 3 — sous-tâches

- [x] 3a. Python embarqué : `scripts/fetch-python.sh` (CPython 3.13 autonome + numpy + matplotlib dans `Vendor/python`, non versionné), copié dans l'app par `build-app.sh` — 188 Mo, signé, testé (graphique matplotlib en 1,4 s)
- [x] 3b. Valeurs inline : la valeur des variables affichée en gris au bout de chaque ligne exécutée (`bc_inline.py` + `InlineValuesDrawing.swift`, ×N si la ligne a tourné plusieurs fois, atténuées quand le code a changé, réglage Éditeur)
- [x] 3c. Bac à sable du système (`sandbox-exec`) en mode Live : pas de réseau, écriture seulement dans le dossier temporaire (`SystemSandbox.swift`, aussi pas de sous-processus ; testé avec une écriture via ctypes qui contourne Python)
- [x] 3d. Réserve de processus chauds : un Python déjà prêt (numpy + matplotlib préchargés) attend le prochain lancement, un par mode (sûr / normal) ; reçoit le code par stdin, puis stdin est fermé ; relancé en arrière-plan après chaque exécution (`WarmPool.swift`, 4 tests)
- [x] Livraison : app sur le disque SATA + push GitHub

## Étape 4 — sous-tâches

- [x] 4a. Moteur : `SystemProbe` (CPU ticks, RAM, pression, GPU `IOAccelerator`, ANE `H11ANEIn`, thermique, `proc_pid_rusage`, descendants), `ResourceSampler` (CPU/énergie par groupe), `MetricsSnapshot`, `MetricsHistory` (anneau), `TokenRateMeter` (débit IA) — 17 tests
- [x] 4b. Intégration : module `SystemMonitor` dans `Package.swift`, cible de tests `SystemMonitorTests`
- [x] 4c. Modèle d'observation `MonitorModel` (timer configurable, pause si moniteur coupé ou app en arrière-plan)
- [x] 4d. Interface : widget CPU/RAM dans la barre d'outils + détail avec courbes (Canvas), tuiles GPU/ANE/thermique/pression, app vs code, jetons IA
- [x] 4e. Réglages > Moniteur : activation, intervalle 1–10 s, affichage dans la barre ; localisation FR/EN
- [x] Livraison : app sur le disque SATA + push GitHub

## Notes

- Compiler : `./scripts/build-app.sh` (se replie sur les Command Line Tools tant que la licence Xcode n'est pas acceptée).
- Tests : `./scripts/test.sh`.
- Un commit après chaque sous-tâche qui compile.
- 2a : pas encore de surveillance des changements faits sur le disque par d'autres apps (bouton « Actualiser » en attendant).
- ⌘W reste « Fermer la fenêtre » ; fermer un onglet = ⌥⌘W.
