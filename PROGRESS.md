# BetterCoding — suivi de progression

> Mis à jour à la fin de chaque sous-tâche. En cas de coupure, reprendre ici.

**Étape actuelle :** 1 — fonds d'écran, voile, mode économie, onboarding
**Sous-tâche en cours :** aucune — étape 1 terminée et livrée ; prochaine : étape 2 (éditeur complet)
**Dernier fichier modifié :** README.md

## Tableau des étapes

| Étape | Statut | Détail |
|---|---|---|
| 1. Squelette, layout, Liquid Glass, fonds | ✅ | Fenêtre, Liquid Glass, fonds image/vidéo, voile, économie, accueil, icône |
| 2. Éditeur + Python embarqué | 🟡 | Éditeur provisoire ✅ · tree-sitter, Python.framework ⬜ |
| 3. Exécution Live | 🟡 | Live, processus séparé, délai, mode sûr, ▶ ⌘R ✅ · valeurs inline, bac à sable système ⬜ |
| 4. Moniteur | ⬜ | |
| 5. Apple Intelligence | ⬜ | Détection de disponibilité seulement |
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
- [x] Logo / icône de l'app — `scripts/make-icon.sh` → `Support/AppIcon.icns`
- [x] Livraison : app sur le disque SATA + push GitHub

## Notes

- Compiler : `./scripts/build-app.sh` (se replie sur les Command Line Tools tant que la licence Xcode n'est pas acceptée).
- Tests : `./scripts/test.sh`.
- Un commit après chaque sous-tâche qui compile.
