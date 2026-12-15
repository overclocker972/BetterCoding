# BetterCoding — suivi de progression

> Mis à jour à la fin de chaque sous-tâche. En cas de coupure, reprendre ici.

**Étape actuelle :** 20 (ton propre LLM)
**Sous-tâche en cours :** aucune — étape 20 livrée
**Dernier fichier modifié :** README.md

> Pendant une coupure, une autre IA a travaillé sur le projet (commits « Codebuff » `e96900b` → `9c2093e`).
> Revue faite le 11/12/2026 : voir « Revue du travail de l'autre IA » en bas.

## Tableau des étapes

| Étape | Statut | Détail |
|---|---|---|
| 1. Squelette, layout, Liquid Glass, fonds | ✅ | Fenêtre, Liquid Glass, fonds image/vidéo, voile, économie, accueil, icône |
| 2. Éditeur + Python embarqué | ✅ | Explorateur, coloration complète, repli, multi-curseurs, minimap · Python 3.13 embarqué (numpy, matplotlib) livré à l’étape 3a |
| 3. Exécution Live | ✅ | Live, processus séparé, délai, mode sûr, ▶ ⌘R, valeurs inline, bac à sable système, processus chauds |
| 4. Moniteur | ✅ | Moteur Mach/IOKit + UI + réglages + 19 tests ; mesures hors du fil principal |
| 5. Apple Intelligence | ✅ | 5a ✅ (couche `AIProvider`) · 5b ✅ (chat en flux) · 5c ✅ (diff Appliquer / Refuser) · 5d ✅ (Corriger avec l'IA + leçons) · 5e ✅ (menu clic droit IA) · 5f ✅ (Réglages > IA) · 5g ✅ (autocomplétion inline) |
| 6. Modèles locaux | ✅ | 6a–6e ✅ (catalogue, téléchargement, llama.cpp, gestionnaire, modèle par usage) · 6f MLX ✅ (via Python intégré + mlx-lm, installé à la demande) |
| 7. Musique | ✅ | 7a ✅ (module `MusicControl`) · 7b ✅ (mini-lecteur) · 7c ✅ (réglages, pochette) |
| 8. Fonctions IDE | ✅ | Terminal ✅ · 8a palette ✅ · 8b IA directe ✅ · 8c Git ✅ · 8d LSP ✅ · 8e débogueur ✅ |
| 9. Autres langages, réglages, polish | ✅ | Réglages 10 sections FR/EN ✅ · 9a autres langages ✅ · 9b paquets Python ✅ · 9c pytest ✅ · 9d focus + historique ✅ · 9e finitions ✅ |
| 10a. Disposition | ✅ | |
| 10b. Aperçu HTML | ✅ | Un seul fichier HTML · bonus : serveur de dev local (dossier du projet) |
| 10c. Aperçu Python graphique | ✅ | turtle, matplotlib · bonus : apps web Python (Flask, Streamlit…) |
| 10d. Lien code ↔ aperçu | ✅ | |
| 10e. Préréglages | ✅ | |
| 11. Aperçus Python à fenêtre | ✅ | 11a pygame · 11b tkinter · 11c PyQt/PySide |
| 12. Aperçu SwiftUI | ✅ | 12a fenêtre native, 12b choix du #Preview |
| 13. Notebooks Jupyter (.ipynb) | ✅ | cellules, noyau Python, exécution par cellule |
| 14. Leçons / mode professeur | ✅ | parcours, exercices, quiz, indices, suivi |
| 15. Inspecteur de données | ✅ | DataFrames en tableau, plotly |
| 16. Éditeur avancé | ✅ | recherche/remplacement regex, accolades colorées, survol et renommage LSP, ruff |
| 17. Historique IA et session | ✅ | conversations IA par projet, restauration de session |
| 18. Export | ✅ 15/12/2026 | code (HTML, PDF), capture stylée, bilan de leçon |
| 19. Raccourcis et vue scindée | ✅ 15/12/2026 | raccourcis personnalisables, éditeur scindé ; 16 tests |
| 20. Ton propre LLM | ✅ 15/12/2026 | serveur compatible OpenAI pour toutes les fonctions IA ; clé dans le Trousseau ; 14 tests |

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

## Étape 5 — sous-tâches

- [x] 5a. Couche IA : protocole `AIProvider`, fournisseur Apple Intelligence (FoundationModels, réponse en flux), construction du contexte avec budget (fenêtre de 4 096 jetons), outils limités au dossier du projet (`ProjectSandbox`, lecture seule), diff ligne à ligne (`CodeDiff`), `AIChatModel` réécrit ; 19 tests (`AIEngineTests`)
- [x] 5b. Chat à droite : réponse en flux, blocs de code (copier), arrêt, effacer, jetons/s ; une seule conversation partagée (`AppModel.ai`)
- [x] 5c. Écriture de code en direct : proposition affichée en diff, Appliquer / Refuser (⌘Z annule ; extrait retrouvé si le fichier a changé ailleurs, sinon refus sûr)
- [x] 5d. Débogage (« Corriger avec l'IA » sur une erreur) + leçons adaptées au niveau choisi à l'accueil
- [x] 5e. Actions au clic droit dans l'éditeur : expliquer, corriger, améliorer, commenter, écrire des tests
- [x] 5f. Réglages > IA : chaque fonction désactivable
- [x] 5g. Autocomplétion inline (texte fantôme, Tab pour accepter, Échap pour ignorer ; 600 ms après la frappe, fin de ligne seulement) ; 6 tests
- [x] Livraison : app sur le disque SATA + push GitHub (11/12/2026)

## Étape 6 — sous-tâches

Machine de test : M1, 8 Go de RAM. Xcode est installé mais sa licence n'est pas acceptée : pas de compilateur Metal (`xcrun metal`), ce qui bloque MLX Swift (ses shaders Metal se compilent avec Xcode). llama.cpp passe par son XCFramework officiel (Metal déjà compilé).

- [x] 6a. Module `LocalModels` : catalogue de modèles conseillés (GGUF, plusieurs quantizations), dossier des modèles, import d'un fichier local, suppression, taille disque, RAM estimée, compatibilité avec la machine ; tests
- [x] 6b. Téléchargement depuis Hugging Face avec progression, annulation et reprise ; tests (serveur local)
- [x] 6c. llama.cpp embarqué (XCFramework officiel, binaryTarget) + `LlamaProvider` (flux, modèle de chat, arrêt)
- [x] 6d. Gestionnaire de modèles dans Réglages > IA (télécharger, importer, supprimer, RAM, alerte si RAM insuffisante)
- [x] 6e. Paramètres : température, contexte, prompt système ; modèle différent par usage (chat / autocomplétion / débogage / leçons)
- [x] 6f. MLX : MLX Swift reste impossible (le Metal Toolchain renvoie 403 pour Xcode 27.2), donc MLX passe par le Python intégré + le paquet pip `mlx-lm` (~490 Mo), installé à la demande depuis Réglages > Modèles. Processus `mlx_worker.py` (JSON par lignes), `MLXRuntime`, `MLXProvider`, catalogue MLX (téléchargement, pause, reprise) ; tests (dont génération réelle avec `BC_MLX_MODEL`)
- [x] Livraison : app sur le disque SATA + push GitHub

## Étape 7 — sous-tâches

Musique et Spotify sont pilotés par AppleScript (`NSAppleScript`, aucune API privée). Un lecteur fermé n'est jamais lancé : on vérifie d'abord qu'il tourne.

- [x] 7a. Module `MusicControl` : sources, scripts AppleScript, lecture des réponses, exécution sur une file à part, modèle (rafraîchissement + notifications des lecteurs) ; 14 tests
- [x] 7b. Mini-lecteur dans la barre d'outils + fenêtre (titre, artiste, progression, volume, précédent / lecture / suivant) ; `NSAppleEventsUsageDescription`
- [x] 7c. Réglages > Musique (activer, lecteur : auto / Apple Music / Spotify, afficher dans la barre) + pochette ; textes FR/EN
- [x] Livraison : app sur le disque SATA + push GitHub

## Étape 8 — sous-tâches

- [x] 8a. Palette de commandes (⇧⌘P) et ouverture rapide de fichiers (⌘P) : recherche floue (`FuzzyMatch`), lettres trouvées en gras, ↑↓ Entrée Échap, « > » pour passer aux commandes
- [x] 8b. L'IA écrit directement dans l'éditeur (mode Code actif par défaut, écriture en direct ligne par ligne pendant le flux, bouton Annuler ; si l'utilisateur tape, l'IA s'arrête et garde la proposition ; arrêt/erreur → fichier d'origine remis ; réglage « L'IA écrit dans l'éditeur »)
- [x] 8c. Git : état et branche, marques dans l'explorateur, différences dans la marge, panneau de commit
- [x] 8d. LSP : module `LanguageServer` (client JSON-RPC, sourcekit-lsp pour Swift/C, jedi-language-server embarqué pour Python, pyright/pylsp/typescript s'ils sont installés) ; soulignés ondulés des erreurs + infobulle, ⌘-clic / clic droit « Aller à la définition » ; réglage Éditeur > Serveur de langage ; 11 tests
- [x] 8e. Débogueur Python (bdb) : clic dans la marge = point d'arrêt (pastille rouge), ligne en pause surlignée en jaune, onglet « Débogage » du panneau du bas (pile d'appels, variables locales/globales, sortie), menu Débogage (⇧⌘D démarrer, ⌃⌘Y continuer, F6/F7/F8 pas à pas, ⇧⌘. arrêter), commandes dans la palette ; 5 tests
- [x] Livraison : app sur le disque SATA + push GitHub (11/12/2026)

## Étape 9 — sous-tâches

- [x] 9a. Exécution des autres langages (`CodeLanguage` + `CodeRunner`) : JavaScript, TypeScript, Swift, C, C++, Objective-C, Go, Rust, Java, Kotlin, Ruby, Perl, PHP, Lua, R, Julia, Dart, Elixir, Haskell, sh, zsh ; outils cherchés dans le PATH, Homebrew et Xcode ; compilation puis lancement ; erreurs avec numéro de ligne dans l'éditeur ; bac à sable en Live ; Live seulement pour les langages interprétés (▶ ⌘R pour tous) ; message « pas installé » avec la commande Homebrew ; 14 tests
- [x] 9b. Paquets Python (`PythonPackages` + feuille « Paquets Python ») : installer/supprimer avec pip pour « tous les projets » (dossier de l'app, rangé par version de Python, ajouté à la fin de `sys.path`) ou dans le `.venv` du projet (créé en un clic) ; journal de pip en direct, bouton Arrêter ; noms vérifiés (pas d'options pip) ; les paquets fournis avec l'app ne sont jamais supprimés ; bouton « Installer « pkg » » sous une erreur `ModuleNotFoundError` (cv2 → opencv-python…) ; chemins transmis à l'exécution, au débogueur et aux apps web (PYTHONPATH) ; menu Exécuter + palette ; 11 tests
- [x] 9c. Tests pytest (`PythonTestRunner` + plugin `bc_pytest.py` + onglet « Tests » du panneau du bas) : pytest fourni avec l'app ; ⌘U lance tous les tests du projet, ⇧⌘U ceux du fichier courant ; résultats en direct, groupés par fichier, avec durée, message et trace dépliable ; clic → ouvre le fichier à la bonne ligne ; compteurs réussis/échoués/ignorés ; bouton Arrêter ; si pytest manque (venv), bouton « Installer pytest » ; mode sûr respecté ; 6 tests (+ marge du faux serveur dans le test de reprise des téléchargements)
- [x] 9d. Historique local des fichiers (`LocalHistory` + `HistoryDiff` + feuille « Historique du fichier », ⌃⌘H) : copie à l'ouverture, à chaque enregistrement et avant que l'IA n'écrive (au plus une toutes les 30 s) ; liste des versions avec la raison ; vue « Différences » ou « Version complète » ; Restaurer (le texte actuel est gardé avant) ; Copier ; effacer pour un fichier ou tout ; réglages : activer, nombre de versions (5…200), place utilisée. Mode focus (⌃⌘↩) : seul l'éditeur reste, centré, bouton « Quitter le mode focus » ; la disposition d'avant n'est jamais perdue (rien n'est enregistré en mode focus) ; 9 tests
- [x] 9e. Finitions : Réglages > Raccourcis rempli (liste en lecture seule, 6 groupes, FR/EN, reprise des menus) ; chaque réglage vérifié (tous utilisés par l'app) ; 584 clés FR = 584 clés EN, aucun texte en dur ; conflit de nom `LineDiff` réglé (`HistoryDiff`) ; build sans avertissement ; app lancée : ~105 Mo, 0 % de processeur au repos ; tous les tests passent
- [x] Livraison : push GitHub + app sur le disque SATA (13/12/2026)

## Étape 11 — sous-tâches

- [x] 11a. pygame : pilote vidéo factice, images envoyées au panneau (≈30 i/s), clavier et souris renvoyés au programme
- [x] 11b. tkinter : vraie fenêtre Tk sans bordure posée sur le panneau (suit ses déplacements, se cache quand il n'est plus visible, l'éditeur garde le clavier)
- [x] 11c. PyQt / PySide : vraie fenêtre Qt sans bordure posée sur le panneau (même principe que tkinter ; Qt s'installe avec pip, le bouton « installer le module » le propose)
- [x] Livraison : app sur le disque SATA + push GitHub (13/12/2026)

## Étape 12 — sous-tâches

- [x] 12a. Aperçu SwiftUI (`SwiftUIPreviewSource` + `SwiftUIPreviewRunner`) : un fichier `.swift` qui importe SwiftUI est compilé avec swiftc (macros #Preview réécrites en vues, `@Previewable` devient une propriété, `@main` retiré ; sans #Preview : `ContentView` ou la première vue), puis ouvert en vraie fenêtre sans bordure posée sur le panneau d'aperçu (comme tkinter) ; binaire en cache (10 au plus) ; bac à sable en Live ; erreurs de compilation sur la bonne ligne ; message « Compilation… » pendant la compilation ; messages si Xcode manque ; 11 tests
- [x] 12b. Barre au-dessus de l'aperçu SwiftUI : sélecteur en segments quand le fichier a plusieurs #Preview (nom, sinon « Aperçu N » ; revient au premier quand on change de fichier) ; recompilation non bloquante : l'ancienne fenêtre reste affichée (« Mise à jour… ») jusqu'à l'ouverture de la nouvelle, puis est fermée ; si la compilation échoue, l'ancienne vue reste et l'erreur va dans Problèmes ; pas de relance si le code n'a pas changé
- [x] Livraison : app sur le disque SATA + push GitHub (14/12/2026)

## Étape 13 — sous-tâches
- [x] 13a — Lecture, affichage et édition des .ipynb : `Core/Notebook.swift` (format nbformat 4, JSON réécrit à l'identique), `Core/MarkdownBlocks.swift` (cellules de texte), `NotebookModel.swift` + `NotebookView.swift` (cellules colorées, Markdown mis en forme, sorties texte/images/erreurs, ⇧↩, ajouter/déplacer/supprimer, vue JSON). Tests : NotebookTests (10), MarkdownBlocksTests (7).
- [x] 13b — Noyau Python persistant (`Runtime/bc_kernel.py`) et sa session Swift (`PythonKernel`) : variables gardées, sorties riches, `input()`, figures matplotlib, Ctrl-C qui garde les variables ; 13 tests. Correctif : les processus lancés partent avec un masque de signaux vide (sinon SIGINT restait bloqué)
- [x] 13c — Exécution des cellules : bouton ▶ par cellule, ⇧↩ (exécute et passe à la suivante), ⌘↩ (exécute sur place), « Tout exécuter » (s'arrête à la première erreur, les suivantes sont marquées « annulée »), Interrompre, Redémarrer, état du noyau (pastille), champ `input()` dans la cellule, sorties et compteurs enregistrés dans le .ipynb. Un noyau par notebook, lancé dans le dossier du fichier, avec les paquets du projet et le mode sécurisé ; arrêté à la fermeture de l'onglet ou de l'app. Nouvelle cible de tests WorkbenchTests : NotebookExecutionTests (10).
- [x] Livraison : app sur le disque SATA + README + push GitHub (14/12/2026)

## Étape 14 — sous-tâches
- [x] 14a — Modèle des leçons (`Core/Lessons.swift`) : parcours, leçon (explication, exercice, vérifications, 3 indices, quiz) en français et en anglais ; parcours Python intégré ; suivi de progression enregistré (exercices réussis, indices vus, essais, meilleur score aux quiz)
- [x] 14b — Vérification des exercices (`Execution/LessonChecker` + `Runtime/bc_lesson.py`) : le code de l'élève est exécuté à part (mode sûr, délai), puis chaque vérification est évaluée ; résultat par vérification
- [x] 14c — Mode Leçons dans l'app : onglet « Leçons » de la barre latérale (parcours, progression), panneau de la leçon (explication, « Vérifier », indices un par un, solution débloquée après 3 indices ou 3 essais, quiz), exercice ouvert dans l'éditeur, relecture par l'IA sans donner la solution. `LessonsModel.swift` + `LessonPane.swift` (remplace l'aperçu pendant une leçon, disposition « Leçon »), exercices dans `Application Support/BetterCoding/Lessons`. Tests : LessonsModelTests (7)
- [x] 14d — Exercices générés par l'IA selon le niveau (format JSON vérifié, avec indices et vérifications) + tests — `AIEngine/LessonGenerator.swift` (demande + lecture du JSON, vérifications dangereuses refusées), `LessonsModel.generate` (2 essais, la solution doit réussir et le code de départ échouer, vérifié avec Python), section « Exercice de l'IA » dans la liste des leçons (sujet facultatif, suppression par clic droit) ; tests LessonGeneratorTests (7) + LessonsGenerationTests (3)
- [x] Livraison : app sur le disque SATA + README + push GitHub (14/12/2026)

## Étape 15 — sous-tâches
- [x] 15a — Tableaux côté Python (`describe_table` dans runner.py : DataFrame, Series, ndarray, listes de lignes ou de dicts ; 500 lignes, 50 colonnes, 20 000 cellules au plus ; pandas/numpy jamais importés par le runtime) + modèle Swift `DataTable` (tri numérique, recherche, statistiques, CSV) / `VariableSnapshot.table` ; tests DataTableTests (5) + RuntimeTableTests (2)
- [x] 15b — Onglet « Variables » du panneau du bas, vue de données (grille, tri, recherche, statistiques, copie CSV), petit tableau dans l'aperçu
  - `VariablesPane.swift` : liste filtrable + `DataGridView` (en-têtes cliquables : croissant → décroissant → ordre d'origine, recherche, ligne Σ min/max/moyenne/vides, copie CSV des lignes affichées, mention « aperçu » si tronqué).
  - `BottomTab.variables` ; `PythonReportRenderer.tableHTML` (20 premières lignes). Test : `PythonReportRendererTests.showsFirstRowsOfDataTables`.
- [x] 15c — Graphiques plotly dans l'aperçu (paquet embarqué, shim `bc_plotly`, plotly.min.js intégré)
  - `shims/bc_plotly.py` : crochet d'import sur `plotly.io._renderers` (plotly n'est chargé que si le script l'importe), moteur de rendu « bettercoding » par défaut → `fig.show()` envoie la figure JSON (`format="plotly"`).
  - `PythonReportRenderer` : plotly.js (lu sur le disque, en cache) intégré une fois par page, un `Plotly.newPlot` par figure, `</` échappé ; message si plotly.js manque. `fetch-python.sh` installe plotly.
  - Tests : `plotlyFigureIsSentToThePreview`, `embedsPlotlyOnceAndDrawsEachFigure`, `plotlyWithoutLibraryShowsMessage`.
- [x] Livraison : app sur le disque SATA + README + push GitHub (14/12/2026)

## Étape 16 — sous-tâches

- [x] 16a Rechercher / remplacer (regex) — moteur `Core/TextSearch.swift` (11 tests) + barre ⌘F/⌥⌘F dans l'éditeur (`Workbench/FindReplace.swift` : surlignage des résultats, ⌘G/⇧⌘G, remplacer / tout remplacer en une annulation, menu Édition › Rechercher branché) + 6 tests
- [x] 16b Accolades colorées + accolade correspondante — `Core/Syntax/BracketPairs.swift` (niveaux, paires, orphelines, chaînes/commentaires ignorés ; 7 tests) + `Workbench/BracketHighlighting.swift` (3 couleurs par niveau, orphelines en rouge, paire autour du curseur encadrée, réglage « Accolades colorées ») + 4 tests
- [x] 16c Survol et renommage LSP : bulle d'aide après 700 ms sur un mot (type + doc du serveur, code en chasse fixe), « Renommer le symbole » au clic droit (tous les fichiers du projet, ouverts ou non), réglage pour couper la bulle
- [x] 16d ruff : `LanguageServer/Ruff.swift` (vérification `check` en JSON 400 ms après la frappe, fusionnée avec les diagnostics LSP ; « Formater le document » ⇧⌥F et « Corriger les problèmes » au clic droit et dans le menu Édition, seule la partie changée est remplacée, une annulation) ; ruff 0.17 installé par `fetch-python.sh` ; réglage « Vérification ruff » ; 6 tests (dont 3 avec le vrai ruff)
- [x] Livraison : app sur le disque SATA + README + push GitHub (15/12/2026)

## Étape 17 — sous-tâches

- [x] 17a Historique des conversations IA par projet — `AIEngine/ConversationStore.swift` (un dossier par projet dans Application Support, JSON par conversation, 50 gardées au plus) ; `AIChatModel` enregistre après chaque réponse et chaque appliquer/refuser, reprend la dernière conversation à l'ouverture du projet ; panneau IA : menu Historique (ouvrir/supprimer), bouton « Nouvelle conversation » ; 7 tests
- [x] 17b Restauration de session — `EditorViewState` dans `WorkspaceSession` (sélection, ligne, défilement par chemin de fichier, JSON dans UserDefaults, 200 fichiers gardés au plus, suit les renommages) ; `CodeTextView` remet la sélection à l'ouverture du fichier puis le défilement après la mise en page, envoie la position à chaque déplacement ou défilement ; l'état des panneaux était déjà gardé par `LayoutStore` ; 5 tests
- [x] Livraison : app sur le disque SATA + README + push GitHub (15/12/2026)

## Étape 18 — sous-tâches

- [x] 18a Export du code — `Core/Syntax/CodeExport.swift` : thèmes `CodeTheme` (sombre, clair, minuit, papier ; la coloration de l'éditeur lit les thèmes clair/sombre), découpe en morceaux colorés (état du lexer gardé d'une ligne à l'autre, \r\n géré), page HTML autonome (styles en ligne, numéros de ligne) ; `Workbench/CodeExportPanels.swift` : Fichier > Exporter (HTML, PDF ⇧⌘E) et palette, PDF A4 coupé en pages par `NSPrintOperation` ; 8 tests
- [x] 18b Capture stylée en image : Fichier > Exporter > Capture stylée (⌥⇧⌘E) ou palette. Lignes sélectionnées (sinon tout le fichier, 120 lignes max), indentation commune retirée, vrais numéros de ligne. Fond en dégradé, fenêtre à 3 pastilles, 4 thèmes, marge réglable ; image PNG nette (×2) à copier ou enregistrer. Tests : `CodeExcerptTests`, `CodeSnapshotTests`.
- [x] 18c Bilan d'une leçon réussie : bouton « partager » dans l'en-tête de la leçon (menu HTML / PDF). `Core/LessonReport.swift` construit le bilan (parcours, leçon, date de réussite, niveau, vérifications, indices, solution regardée, meilleur score du quiz, consigne, code de l'élève coloré), en français ou en anglais ; `Workbench/LessonReportExport.swift` écrit la page HTML ou le PDF A4. Tests : `LessonReportTests`, `LessonReportExportTests`.
- [x] Livraison : push GitHub + app sur le disque SATA (15/12/2026)

## Étape 19 — sous-tâches

- [x] 19a Raccourcis personnalisables — `SettingsStore/Shortcuts.swift` : `KeyCombo` (touche + ⌃⌥⇧⌘, affichage façon menus macOS, combinaisons réservées refusées, ⌘ ou ⌃ obligatoire sauf F1–F20), `ShortcutAction` (39 actions avec ⌘\ de 19b, rangées par groupe, défauts = anciens raccourcis), `customShortcuts` dans les réglages (seuls les changements sont gardés, une combinaison déjà prise est retirée de l'autre action) ; `Workbench/ShortcutBindings.swift` : les menus, la palette et les bulles d'aide lisent les réglages ; Réglages > Raccourcis : clic puis combinaison, Échap annule, ⌫ retire, bouton rétablir par ligne et « Tout rétablir » ; 11 tests
- [x] 19b Éditeur scindé — second volet à droite de l'éditeur (⌘\, bouton de la barre d'onglets, menu Présentation, palette) ; menu d'en-tête pour choisir le fichier du volet, recherche propre au volet, pas de minimap ; les deux volets partagent le même texte (une frappe dans l'un apparaît dans l'autre, ⌘Z garde son historique) ; les notebooks restent hors du volet ; fermer l'onglet ferme le volet ; 5 tests
- [x] Livraison (486 tests passent, README, app sur le disque SATA, GitHub)

## Étape 20 — sous-tâches

- [x] 20a Moteur `OpenAICompatibleProvider` (`AIEngine`) : flux SSE ou réponse JSON entière, outils `read_file`/`list_files` (6 tours au plus, nouvel essai sans outils si le serveur les refuse), blocs `<think>` masqués, erreurs traduites, liste des modèles (`/v1/models`). `Core/AIServer` (adresse normalisée), `APIKeyStore` (Trousseau), `SettingsValues.aiServers`, `ProviderChoice` : serveur > modèle local > Apple
- [x] 20b Réglages > IA > « Ton propre LLM » (`Workbench/AIServerSection.swift`) : ajout, modification, suppression, test de connexion, choix du modèle, clé facultative ; textes FR/EN
- [x] 20c Tests : faux serveur `URLProtocol` (flux, outils, refus des outils, mauvaise clé, erreurs, modèles, réflexion masquée), réglages sans clé, choix du moteur ; 500 tests passent
- [x] Livraison (README, app sur le disque SATA, GitHub)

## Revue du travail de l'autre IA (11/12/2026)

Gardé tel quel : moniteur (étape 4), serveur de dev, lancement d'apps web, `scripts/test.sh` (BC_PYTHON).
Corrigé :
- Numérotation : le serveur de dev et les apps web étaient appelés « étape 5 » ; ce sont des bonus de l'aperçu (10b/10c). L'étape 5 reste Apple Intelligence.
- `PythonLocator` : la recherche de Python dans le dossier courant est annulée (dossier arbitraire dans l'app livrée ; les tests passent par BC_PYTHON).
- Moniteur : mesures déplacées dans l'acteur `SamplingEngine` (hors du fil principal), intervalle doublé en mode Économie d'énergie, GPU et icône thermique dans la barre, ligne « Jetons IA » toujours visible (« – »).
- Apps web : fin de flux gérée (le gestionnaire de lecture tournait en boucle), Streamlit lancé avec `streamlit run`, adresse 0.0.0.0 chargée en 127.0.0.1.
À reprendre à l'étape 5 (code IA de l'autre IA) :
- les actions `read_file`/`list_files` lisaient le dossier courant du processus (« / » dans l'app), sans limite au projet ;
- tout le fichier était mis dans les instructions : dépasse vite la fenêtre de 4 096 jetons, et la conversation repartait de zéro à chaque frappe ;
- pas d'abstraction `AIProvider`, pas de flux, pas de réglages, texte « Code » non traduit, pas de tests.

## Notes

- Compiler : `./scripts/build-app.sh` (se replie sur les Command Line Tools tant que la licence Xcode n'est pas acceptée).
- Tests : `./scripts/test.sh`.
- Un commit après chaque sous-tâche qui compile.
- 2a : pas encore de surveillance des changements faits sur le disque par d'autres apps (bouton « Actualiser » en attendant).
- ⌘W reste « Fermer la fenêtre » ; fermer un onglet = ⌥⌘W.
