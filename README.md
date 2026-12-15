# BetterCoding

**IDE macOS natif, avec exécution en direct et une IA locale — ou ton propre LLM.**
Swift 6 · SwiftUI + AppKit · Liquid Glass (macOS 26+) · Apple Silicon

Le code s'exécute pendant la frappe, sans bouton. Un grand aperçu montre en temps réel ce qu'il produit : page web, dessin turtle, graphiques ou variables.

| Aperçu HTML/CSS/JS en direct | Aperçu Python (turtle, sortie, variables) |
|---|---|
| ![Aperçu HTML](docs/screenshots/apercu-html.png) | ![Aperçu Python](docs/screenshots/apercu-python.png) |

> ✅ **Les 21 étapes de la feuille de route sont terminées.** 500 tests automatiques passent.

**En bref :** aperçu en direct (web, Python, pygame, tkinter/Qt, SwiftUI) · IA qui écrit directement dans l'éditeur (Apple Intelligence, modèle local ou ton propre LLM : Ollama, LM Studio, API…) · notebooks Jupyter · leçons interactives · inspecteur de données · Git · débogueur Python · raccourcis personnalisables · éditeur scindé · français et anglais.

---

## Fonctionnalités

### Disposition
- Fichiers │ **Code (~37 %)** │ **Aperçu en direct (~46 %)** │ IA (repliable), avec le panneau du bas **Terminal · Sortie · Problèmes · Console de l'aperçu**.
- Tous les panneaux sont redimensionnables et repliables. La disposition est **mémorisée par projet**.
- **Préréglages** : Code + Aperçu, Code seul, Aperçu plein écran, Mode leçon (⌃⌘1 à ⌃⌘4).
- **Fenêtre étroite** (MacBook 13") : le panneau IA s'ouvre en superposition, puis le code et l'aperçu passent en onglets.
- **Liquid Glass** sur la barre d'outils, la barre latérale, le panneau IA et le contour de l'aperçu, au-dessus d'un fond animé. La zone de code et le rendu de l'aperçu restent **opaques et immobiles**. Le verre peut être désactivé et respecte « Réduire la transparence » et « Réduire les animations ».

### Fonds d'écran et accueil
- **Fond d'écran** au choix : 6 dégradés animés, une **image** ou une **vidéo en boucle** (galerie dans Réglages > Apparence, avec les fichiers récents). L'app garde sa **propre copie** du fichier importé : le fond reste en place même si l'original est déplacé ou supprimé.
- **Voile** translucide par-dessus : teinte, opacité et flou réglables, pour garder le code lisible.
- **Mode économie** : le fond animé ou la vidéo se met en pause sur batterie, quand le Mac chauffe, en mode Économie d'énergie, quand la fenêtre est inactive ou si « Réduire les animations » est actif.
- **Accueil au premier lancement** : langage préféré (Python ou web), niveau, fond d'écran (dégradé, image ou vidéo). Il peut être rouvert depuis Réglages > Général.
- Icône de l'app générée par `scripts/make-icon.sh`.

### Éditeur et projets
- **Explorateur de projets** : ouvrir un dossier (⇧⌘O) ou des fichiers (⌘O), arborescence, créer, renommer, mettre à la corbeille, projets récents. Les fichiers s'ouvrent en **onglets** (fermer : ⌥⌘W). **Enregistrement automatique** après 0,8 s, et ⌘S.
- **Coloration syntaxique** par un analyseur maison incrémental (seules les lignes modifiées sont réanalysées) : Python, HTML, CSS, JavaScript, TypeScript, JSON, Swift, C, C++, Java/Kotlin, Rust, Go, shell, Markdown.
- **Repli de code** : chevrons dans la marge, pastille « ⋯ » cliquable, ⌥⌘← / ⌥⌘→ (tout : ⌥⇧⌘← / ⌥⇧⌘→). Le texte replié se rouvre tout seul quand on le modifie ou qu'une recherche y mène.
- **Multi-curseurs** : ⌥-clic pour ajouter un curseur, ⌘D occurrence suivante, ⇧⌘L toutes les occurrences, ⌥⌘↑ / ⌥⌘↓ curseur au-dessus ou en dessous. Copier/coller garde un morceau par curseur.
- **Minimap** à droite : vue d'ensemble en couleurs, cadre de la zone visible ; cliquer pour y aller, glisser pour défiler. Masquable dans Réglages > Éditeur.
- **Rechercher / remplacer** (⌘F, ⌥⌘F) : texte ou expression régulière, respect de la casse, mot entier ; résultats surlignés, ⌘G / ⇧⌘G pour passer de l'un à l'autre, « Tout remplacer » s'annule en un seul ⌘Z.
- **Accolades colorées** : `()`, `[]` et `{}` changent de couleur selon le niveau, une accolade orpheline est en rouge, la paire autour du curseur est encadrée (réglable).
- **Survol et renommage** (serveur de langage) : une bulle montre le type et la documentation du mot sous la souris ; « Renommer le symbole » au clic droit change le nom dans tous les fichiers du projet.
- **ruff** pour Python (livré dans l'app) : erreurs et avertissements soulignés pendant la frappe ; « Formater le document » (⇧⌥F) et « Corriger les problèmes » au clic droit ou dans le menu Édition, annulables d'un ⌘Z.

### Aperçu en direct
- **HTML/CSS/JS** : rendu WebKit dans un **processus séparé**. Le hot reload passe par du *DOM morphing*, ce qui conserve l'état des champs et le défilement. Un rechargement complet n'a lieu que si les scripts changent, avec un fondu sans clignotement.
- **Python** : dessins **turtle** (module compatible, rendu en SVG, sans fenêtre Tk), **figures matplotlib**, sortie console, erreurs et **variables**.
- **Lien code ↔ aperçu** :
  - ⌥-clic, ou mode lien, sur un élément de l'aperçu : le curseur va à sa ligne de code ;
  - déplacer le curseur dans le code surligne l'élément correspondant ;
  - fonctionne pour le HTML et pour les traits turtle.
- **Tailles d'écran** : adaptatif, bureau, tablette, iPhone et taille personnalisée, avec rotation et zoom de 50 à 200 %.
- **Fenêtre séparée** : l'aperçu peut être détaché, ce qui est pratique avec deux écrans.
- **Console de l'aperçu** : `console.log` et erreurs JS, avec un badge sur l'aperçu.
- **Inspecteur web** de Safari : clic droit, puis « Inspecter l'élément ».
- **Code en erreur** : le **dernier rendu valide** reste affiché sous un voile, avec un badge d'erreur cliquable qui mène à la ligne.
- **Serveur de dev local** : bouton dans l'aperçu pour servir le dossier du projet (127.0.0.1, ports 8000–8099) — utile quand le HTML charge d'autres fichiers.
- **Jeux et fenêtres Python** :
  - **pygame** : le jeu s'affiche dans l'aperçu (≈30 images/s) ; clavier et souris lui sont renvoyés ;
  - **tkinter** et **PyQt / PySide** : la vraie fenêtre, sans bordure, est posée sur l'aperçu et suit ses déplacements ; elle se cache quand l'aperçu n'est plus visible, et l'éditeur garde le clavier ;
  - Qt n'est pas livré avec l'app : `pip install PySide6` (le bouton « installer le module manquant » le propose).
- **Aperçu SwiftUI** : un fichier Swift avec `#Preview` (ou une vue `View`) est compilé à part et sa **vraie fenêtre native** est posée sur l'aperçu. S'il y a plusieurs `#Preview`, une barre permet de choisir lequel afficher. Pendant la recompilation, l'ancienne vue reste affichée (« Mise à jour… ») ; si la compilation échoue, elle reste aussi et les erreurs s'affichent dans l'éditeur. Il faut les outils Swift (Command Line Tools ou Xcode).
- **Apps web Python** : un script Flask, FastAPI ou **Streamlit** est lancé à part et sa page s'affiche dans l'aperçu ; arrêté à la fermeture.
- **Désactivable** : réglage « Aperçu en direct », bouton de la barre d'outils (⌥⌘P) et mode **aperçu manuel** (mise à jour avec ⌘R).

### Exécution
- **Mode Live** : debounce réglable. Chaque frappe annule l'exécution précédente et **tue son processus**.
- **Processus séparé** (`posix_spawn`, groupe de processus dédié) : une boucle infinie ou un plantage n'atteint jamais l'app.
- **Sécurités** :
  - délai maximal réglable ;
  - limite de temps CPU ;
  - arrêt automatique si la sortie devient trop volumineuse ;
  - **mode sûr** qui bloque l'écriture de fichiers, le réseau et les sous-processus en Live (hooks d'audit PEP 578). Avec ⌘R, l'app propose de relancer sans le mode sûr, **après confirmation**.
- **Bac à sable du système** (`sandbox-exec`) en mode Live : pas de réseau, écriture seulement dans un dossier temporaire, pas de sous-processus — même pour du code qui contourne Python (ctypes).
- **Python embarqué** : CPython 3.13 avec numpy et matplotlib, livré dans l'app (rien à installer).
- **Valeurs inline** : la valeur des variables s'affiche en gris au bout de chaque ligne exécutée (×N si la ligne a tourné plusieurs fois).
- **Processus chauds** : un Python déjà prêt, numpy et matplotlib préchargés, attend la prochaine exécution — les graphiques s'affichent presque tout de suite.
- **Mode classique** : bouton ▶ Exécuter (⌘R) et ■ Arrêter (⌘.).

### Autres langages, paquets et tests
- **Plus de 20 langages** avec ▶ Exécuter (⌘R) : JavaScript, TypeScript, Swift, C, C++, Objective-C, Go, Rust, Java, Kotlin, Ruby, Perl, PHP, Lua, R, Julia, Dart, Elixir, Haskell, sh, zsh. Les outils sont cherchés dans le PATH, Homebrew et Xcode ; les langages compilés sont compilés puis lancés. Les erreurs s'affichent dans l'éditeur, à la bonne ligne. Le mode Live marche pour les langages interprétés. Si un outil manque, l'app donne la commande Homebrew à taper.
- **Paquets Python** (menu Exécution > Gérer les paquets Python…) : installer ou supprimer avec pip, soit pour tous les projets, soit dans le `.venv` du projet (créé en un clic). Journal de pip en direct. Après une erreur `ModuleNotFoundError`, un bouton propose d'installer le paquet (cv2 → opencv-python…). Les paquets livrés avec l'app ne sont jamais supprimés.
- **Tests pytest** : ⌘U lance tous les tests du projet, ⇧⌘U ceux du fichier ouvert. Onglet **Tests** du panneau du bas : résultats en direct, groupés par fichier, avec durée, message et trace ; un clic ouvre le test à la bonne ligne. pytest est livré avec l'app.

### Notebooks Jupyter (.ipynb)
- **Ouverture directe** des fichiers `.ipynb` (format nbformat 4) : cellules de code colorées, cellules de texte en Markdown mis en forme, sorties texte, images, tableaux et erreurs. Le JSON est réécrit à l'identique, il reste compatible avec Jupyter et VS Code.
- **Édition** : ajouter, déplacer, supprimer des cellules, passer du code au texte, vue JSON brute.
- **Exécution** : bouton ▶ sur chaque cellule, ⇧↩ (exécute et passe à la suivante), ⌘↩ (exécute sur place), **Tout exécuter** (s'arrête à la première erreur), **Interrompre** et **Redémarrer**. Les variables sont gardées d'une cellule à l'autre, comme dans Jupyter.
- **Noyau Python intégré** : un noyau par notebook, lancé dans le dossier du fichier, avec les paquets du projet et le mode sûr. `input()` ouvre un champ dans la cellule ; les figures matplotlib s'affichent sous la cellule. Les sorties et les numéros d'exécution sont enregistrés dans le fichier.

### IA locale (Apple Intelligence)
Tout tourne sur le Mac, rien n'est envoyé sur Internet.
- **Panneau de chat** à droite : réponse en flux, blocs de code à copier, arrêt, vitesse en jetons/s. L'IA lit le projet (lecture seule, limitée au dossier du projet).
- **L'IA écrit directement dans l'éditeur** : en mode Code, le code apparaît ligne par ligne dans le fichier pendant la réponse. Un bouton **Annuler** remet le fichier d'origine. Si vous tapez pendant l'écriture, l'IA s'arrête et garde sa proposition. En cas d'arrêt ou d'erreur, le fichier d'origine est remis.
- **Code proposé en diff** (si l'écriture directe est désactivée dans Réglages > IA) : Appliquer ou Refuser ; ⌘Z annule.
- **« Corriger avec l'IA »** sur une erreur, avec une explication adaptée à votre niveau.
- **Clic droit dans l'éditeur** : expliquer, corriger, améliorer, commenter, écrire des tests.
- **Autocomplétion inline** : une suggestion grise apparaît en fin de ligne ; **Tab** l'accepte, **Échap** l'ignore.
- **Réglages > IA** : chaque fonction peut être désactivée.

### Modèles locaux (llama.cpp)
Pour utiliser un autre modèle qu'Apple Intelligence, toujours sans Internet une fois le modèle téléchargé.
- **Catalogue de modèles conseillés** (format GGUF) avec taille, mémoire estimée et alerte si le Mac n'a pas assez de RAM.
- **Téléchargement depuis Hugging Face** avec progression, annulation et reprise ; ou **import** d'un fichier `.gguf` déjà présent.
- **llama.cpp embarqué** avec accélération Metal.
- **Réglages** : créativité (précis, équilibré, créatif), taille du contexte, consigne personnelle ajoutée à chaque demande.
- **Un modèle par usage** : un modèle pour le chat, un autre (plus petit et plus rapide) pour l'autocomplétion, le débogage ou les leçons. Les modèles inutilisés sont retirés de la mémoire.
- **MLX** (Apple Silicon) : moteur optionnel à installer depuis **Réglages > Modèles** (environ 490 Mo, via le Python intégré), avec son propre catalogue de modèles MLX (téléchargement, pause, reprise).

### Ton propre LLM (Ollama, LM Studio, llama-server, API)
Branchez le LLM de votre choix : il remplace Apple Intelligence **dans toute l'app**.
- **Ce qu'il fait** : chat, écriture directe dans l'éditeur, diff Appliquer/Refuser, « Corriger avec l'IA », clic droit, autocomplétion, débogage, leçons et exercices, historique des conversations. Si le modèle gère les outils (*tool calling*), il lit aussi les fichiers du projet (lecture seule, limitée au projet).
- **Où** : **Réglages > IA > Ton propre LLM > Ajouter un serveur…**, puis **Tester la connexion** et choisir le modèle dans la liste. Le serveur ajouté devient le moteur principal.
- **Adresses courantes** (tout serveur compatible avec l'API OpenAI `/v1/chat/completions` fonctionne) :

| Serveur | Adresse |
|---|---|
| Ollama | `http://localhost:11434/v1` |
| LM Studio | `http://localhost:1234/v1` |
| llama-server (llama.cpp) | `http://localhost:8080/v1` |
| API en ligne (OpenAI, OpenRouter, Mistral, Groq…) | l'adresse du service, avec une clé |

- **Clé API facultative**, rangée dans le **Trousseau macOS** (jamais dans les réglages ni dans un fichier).
- Réponse en flux, blocs de réflexion (`<think>`) masqués, messages d'erreur clairs (serveur éteint, mauvaise clé, modèle introuvable).
- Exemple avec Ollama : `ollama pull qwen2.5-coder:7b` puis `ollama serve`, et ajoutez `http://localhost:11434/v1`.

### Mini-lecteur de musique
- Le morceau en cours de **Musique** ou **Spotify** s'affiche dans la barre d'outils, avec lecture / pause.
- Un clic ouvre le lecteur : pochette, titre, artiste, album, progression (on peut se déplacer dans le morceau), volume, précédent / suivant.
- **Réglages > Musique** : activer, choisir le lecteur (automatique, Musique ou Spotify), afficher dans la barre, afficher la pochette.
- Pilotage par AppleScript : la première fois, macOS demande l'autorisation (Réglages Système > Confidentialité et sécurité > Automatisation). Un lecteur fermé n'est jamais lancé. Rien n'est interrogé quand l'app n'est pas au premier plan.

### Leçons (mode professeur)
- **Parcours Python** pas à pas : chaque leçon explique une notion, puis propose un exercice à faire **directement dans l'éditeur**.
- **Vérifier** : le code est lancé et contrôlé (résultats attendus, sortie) ; les vérifications réussies ou ratées s'affichent une par une.
- **Indices** dévoilés un à un, **solution** débloquée après quelques essais, petit **quiz** à la fin de la leçon.
- **Progression** gardée sur le Mac (leçons terminées, essais, indices utilisés).
- **Exercices créés par l'IA** : on tape un sujet (« listes », « boucles while »…), l'IA écrit un exercice adapté à votre niveau. Avant de le proposer, l'app vérifie que la solution passe toutes les vérifications et que le code de départ ne les passe pas ; sinon l'IA recommence. Clic droit pour supprimer un exercice créé.

- **Bilan d'une leçon réussie** : un bouton dans l'en-tête de la leçon l'exporte en page HTML ou en PDF (date, niveau, essais, indices, quiz, consigne et votre code coloré).

### Export du code
- **Fichier > Exporter** : le fichier ouvert en page **HTML** autonome ou en **PDF** A4 (⇧⌘E), coloré et numéroté, avec 4 thèmes (sombre, clair, minuit, papier).
- **Capture stylée** (⌥⇧⌘E) : les lignes choisies deviennent une belle image PNG (fenêtre à 3 pastilles, fond en dégradé, marge réglable), à copier ou à enregistrer.

### Inspecteur de données
- Onglet **Variables** du panneau du bas : toutes les variables du script, filtrables par nom.
- **DataFrame pandas, Series, tableaux numpy, listes de lignes ou de dicts** s'ouvrent dans une grille : clic sur une colonne pour trier (croissant, décroissant, ordre d'origine), recherche dans toutes les cases, ligne Σ (min, max, moyenne, cases vides), copie en CSV des lignes affichées.
- Gros tableaux : 500 lignes et 50 colonnes au plus sont envoyées, avec la taille réelle affichée. pandas et numpy ne sont jamais chargés si le script ne les importe pas.
- L'aperçu montre les 20 premières lignes de chaque tableau.
- **Graphiques plotly** : `fig.show()` dessine le graphique interactif (zoom, survol) dans l'aperçu. plotly est livré dans l'app, et plotly.js est intégré à la page : rien n'est chargé depuis Internet.

### Reste de l'interface
- Terminal intégré (SwiftTerm) avec plusieurs onglets (⌃`).
- **Git** : branche et état dans la barre, marques de couleur dans l'explorateur (modifié, ajouté, non suivi), barres de différences dans la marge de l'éditeur, panneau de commit (indexer, désindexer, message, valider).
- **Serveur de langage (LSP)** : erreurs soulignées en vague rouge ou orange avec une infobulle, ⌘-clic ou clic droit « Aller à la définition ». sourcekit-lsp pour Swift et C, jedi-language-server livré dans l'app pour Python, pyright / pylsp / typescript-language-server s'ils sont installés. Réglage dans Éditeur > Serveur de langage.
- **Débogueur Python** : clic dans la marge pour poser un point d'arrêt (pastille rouge), la ligne en pause est surlignée en jaune. Onglet **Débogage** du panneau du bas : pile d'appels (clic = aller à la ligne), variables locales et globales, sortie du programme. Menu Débogage : démarrer ⇧⌘D, continuer ⌃⌘Y, pas à pas F6 / F7 / F8, arrêter ⇧⌘.
- **Palette de commandes** (⇧⌘P) et **ouverture rapide** de fichiers (⌘P) : recherche floue, lettres trouvées en gras, « > » pour passer aux commandes.
- **Historique local des fichiers** (⌃⌘H) : une copie à l'ouverture, à chaque enregistrement et avant que l'IA n'écrive. Liste des versions, différences ou version complète, Restaurer (le texte actuel est gardé avant), Copier. Réglages : activer, nombre de versions gardées, place utilisée, tout effacer. Tout reste sur le Mac.
- **Historique des conversations IA** par projet : chaque conversation est gardée sur le Mac, la dernière revient à l'ouverture du projet. Menu Historique du panneau IA pour rouvrir ou supprimer une conversation, bouton « Nouvelle conversation ».
- **Reprise là où on s'était arrêté** : onglets, onglet actif, curseur, sélection et défilement de chaque fichier, taille et état des panneaux sont restaurés au lancement suivant.
- **Mode focus** (⌃⌘↩) : seul l'éditeur reste à l'écran, centré. La disposition d'avant revient telle quelle en sortant.
- Réglages en 10 sections, interface en **français et en anglais**. Réglages > Raccourcis : chaque raccourci se **change** (clic puis nouvelle combinaison ; Échap annule, ⌫ retire), se rétablit un par un ou tous d'un coup ; les menus, la palette et les bulles d'aide suivent.
- **Éditeur scindé** (⌘\ ou le bouton de la barre d'onglets) : un second volet à droite montre un autre fichier, ou le même ; ce qu'on tape dans un volet apparaît aussitôt dans l'autre.
- **Moniteur de ressources** : CPU, mémoire, GPU, moteur neuronal, thermique, énergie, détail par processus (app, Python, terminal) ; mesures hors du fil principal, rythme ralenti en Économie d'énergie ; widget dans la barre d'outils.

## Feuille de route

| Étape | Contenu | État |
|---|---|---|
| 0 | Socle, réglages, Liquid Glass, fenêtre | ✅ |
| — | Nouvelle disposition et aperçu en direct (HTML, Python, lien code ↔ aperçu, préréglages) | ✅ |
| 1 | Fonds d'écran (image, vidéo, galerie), voile réglable, mode économie, onboarding | ✅ |
| 2 | Éditeur complet (coloration maison incrémentale, minimap, multi-curseurs, repli), explorateur de projets | ✅ |
| 3 | Python embarqué, bac à sable système, réserve de processus chauds, valeurs inline | ✅ |
| 4 | Moniteur de ressources (CPU, mémoire, GPU, moteur neuronal, thermique, énergie, par processus) | ✅ |
| 5 | Aperçu des frameworks web : serveur de dev, Flask/Streamlit, pygame/tkinter/PyQt, SwiftUI | ✅ |
| 6 | IA Apple Intelligence : chat, diff Appliquer/Refuser, débogage, clic droit, autocomplétion, réglages | ✅ |
| 6 bis | Modèles locaux : catalogue, téléchargement, llama.cpp, MLX, réglages, modèle par usage | ✅ |
| 7 | Mini-lecteur de musique (Musique, Spotify) | ✅ |
| 8 | Fonctions IDE : palette, l'IA écrit dans l'éditeur, Git, LSP, débogueur Python | ✅ |
| 9 | Autres langages, paquets Python, pytest, historique local, mode focus, réglages complets | ✅ |
| 10–11 | Jeux pygame dans l'aperçu, fenêtres tkinter / Qt | ✅ |
| 12 | Aperçu SwiftUI : fenêtre native, choix du #Preview, ancienne vue gardée pendant la recompilation | ✅ |
| 13 | Notebooks Jupyter : lecture, édition, noyau Python, exécution des cellules | ✅ |
| 14 | Leçons : parcours Python, vérification dans l'éditeur, indices, quiz, progression, exercices créés par l'IA | ✅ |
| 15 | Inspecteur de données : onglet Variables, grille (tri, recherche, statistiques, CSV), graphiques plotly | ✅ |
| 16 | Éditeur avancé : rechercher/remplacer, accolades colorées, survol et renommage LSP, ruff | ✅ |
| 17 | Historique des conversations IA par projet, restauration du curseur et du défilement | ✅ |
| 18 | Export du code (HTML, PDF), capture stylée en image, bilan d'une leçon réussie | ✅ |
| 19 | Raccourcis personnalisables, éditeur scindé | ✅ |
| 20 | Ton propre LLM : serveur compatible OpenAI (Ollama, LM Studio, API) pour toutes les fonctions IA | ✅ |

**Limites actuelles, en toute transparence :**
- Pour le web, un seul fichier HTML est pris en charge (CSS et JS intégrés au fichier).
- Le tout premier rendu matplotlib après l'ouverture prend environ 1,5 s, le temps de préparer le processus chaud.
- Le bac à sable du système s'applique en mode Live ; avec ⌘R sans mode sûr, le code a les mêmes droits que vous.

## Architecture

```
App/                      point d'entrée (@main)
Modules/
  Core/                   limites, journalisation
  SettingsStore/          réglages + disposition par projet (UserDefaults, décodage tolérant)
  DesignSystem/           Liquid Glass adaptatif, palettes, fond dynamique
  Execution/              PythonRunner (processus séparé), noyau des notebooks, runtime Python (runner, turtle, matplotlib)
  LivePreview/            WKWebView, DOM morphing, instrumentation HTML, rapport Python
  TerminalKit/            onglets de terminal (SwiftTerm)
  AIEngine/               moteurs IA (Apple Intelligence, llama.cpp, MLX, serveur compatible OpenAI)
  LanguageServer/         client LSP (JSON-RPC)
  GitKit/                 état Git, différences, commit
  LocalInference/         llama.cpp et MLX
  LocalModels/            catalogue et téléchargement des modèles
  MusicControl/           mini-lecteur Musique / Spotify
  SystemMonitor/          moniteur de ressources
  Workbench/              fenêtre, panneaux, éditeur, coordinateur Live, menus, réglages
Tests/                    tests unitaires (Swift Testing)
```

Chaque module est un target Swift Package indépendant, compilable et testable sans interface.

## Compiler et lancer

Prérequis : macOS 26 ou plus récent, Apple Silicon, Xcode 26+ **ou** les Command Line Tools.

```bash
git clone https://github.com/overclocker972/BetterCoding.git
cd BetterCoding
./scripts/test.sh                 # 500 tests unitaires
./scripts/build-app.sh debug run  # construit build/BetterCoding.app et le lance
./scripts/build-app.sh release    # version optimisée
```

> Les vues utilisent `@ViewState`, un alias du property wrapper `State`. Il permet de compiler avec les seuls Command Line Tools, où la macro `@State` de macOS 27 n'est pas fournie.

## Confidentialité

Par défaut, tout fonctionne sur le Mac : aucune API cloud, aucun serveur tiers. Avec Apple Intelligence, un modèle local ou un LLM sur votre Mac (Ollama, LM Studio…), votre code n'est envoyé à personne. Seul un serveur distant que **vous** ajoutez reçoit les demandes. Les autres accès réseau sont le téléchargement de modèles et de paquets pip, à votre demande.

## Licence

BetterCoding est distribué sous licence [MIT](LICENSE) : vous pouvez l'utiliser, le modifier et le partager librement, en gardant la mention de copyright.
