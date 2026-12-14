// Parcours Python intégré : 8 leçons pour débutant.
// Les noms de variables et fonctions sont en anglais : les vérifications ne dépendent pas de la langue.

private func t(_ fr: String, _ en: String) -> LocalizedText { LocalizedText(fr: fr, en: en) }

private func q(_ id: String, _ question: LocalizedText, _ choices: [LocalizedText], answer: Int, _ explanation: LocalizedText) -> QuizQuestion {
    QuizQuestion(id: id, question: question, choices: choices, answer: answer, explanation: explanation)
}

extension LessonCourse {
    /// Tous les parcours intégrés à l'app.
    public static let builtIn: [LessonCourse] = [.python]

    public static let python = LessonCourse(
        id: "python-basics",
        title: t("Python — les bases", "Python — the basics"),
        lessons: [
            pythonVariables, pythonStrings, pythonFunctions, pythonConditions,
            pythonLoops, pythonLists, pythonDictionaries, pythonErrors,
        ]
    )

    /// Retrouve une leçon intégrée ou générée par son identifiant.
    public static func lesson(id: String, generated: [Lesson] = []) -> Lesson? {
        for course in builtIn { if let lesson = course.lessons.first(where: { $0.id == id }) { return lesson } }
        return generated.first { $0.id == id }
    }
}

// MARK: - 1. Variables

private let pythonVariables = Lesson(
    id: "py-01-variables",
    title: t("Variables et calculs", "Variables and arithmetic"),
    summary: t("Ranger une valeur sous un nom et calculer avec.", "Store a value under a name and compute with it."),
    explanation: t(
        """
        Une **variable** est un nom qui désigne une valeur. On la crée avec `=` :

        ```python
        age = 12
        price = 3.5
        ```

        On peut ensuite calculer avec : `+`, `-`, `*`, `/` (division), `//` (division entière), `%` (reste) et `**` (puissance).

        ```python
        total = price * 4   # 14.0
        ```

        `print(...)` affiche une valeur dans la console.
        """,
        """
        A **variable** is a name that refers to a value. You create it with `=`:

        ```python
        age = 12
        price = 3.5
        ```

        Then you can compute with it: `+`, `-`, `*`, `/` (division), `//` (integer division), `%` (remainder) and `**` (power).

        ```python
        total = price * 4   # 14.0
        ```

        `print(...)` shows a value in the console.
        """
    ),
    task: t(
        "Crée `width` qui vaut `7` et `height` qui vaut `3`. Calcule `area`, l'aire du rectangle, **à partir de ces deux variables**, puis affiche-la avec `print`.",
        "Create `width` equal to `7` and `height` equal to `3`. Compute `area`, the rectangle's area, **from those two variables**, then show it with `print`."
    ),
    starterCode: t(
        "# Crée width et height ici\n\n\n# Calcule area puis affiche-la\n",
        "# Create width and height here\n\n\n# Compute area then print it\n"
    ),
    checks: [
        LessonCheck("width == 7 and height == 3", t("`width` vaut 7 et `height` vaut 3.", "`width` is 7 and `height` is 3.")),
        LessonCheck("area == 21", t("`area` vaut 21.", "`area` is 21.")),
        LessonCheck("'21' in output", t("L'aire est affichée avec `print`.", "The area is printed with `print`.")),
    ],
    hints: [
        t("Une variable se crée avec un nom, `=`, puis la valeur.", "A variable is created with a name, `=`, then the value."),
        t("L'aire d'un rectangle, c'est la largeur multipliée par la hauteur : l'opérateur est `*`.", "A rectangle's area is width times height: the operator is `*`."),
        t("Écris `area = width * height`, puis passe `area` à `print`.", "Write `area = width * height`, then pass `area` to `print`."),
    ],
    solution: "width = 7\nheight = 3\narea = width * height\nprint(area)\n",
    quiz: [
        q("py-01-q1", t("Que vaut `7 // 2` ?", "What is `7 // 2`?"),
          [t("3.5", "3.5"), t("3", "3"), t("1", "1")], answer: 1,
          t("`//` est la division entière : elle garde la partie entière, 3.", "`//` is integer division: it keeps the whole part, 3.")),
        q("py-01-q2", t("Que vaut `7 % 2` ?", "What is `7 % 2`?"),
          [t("1", "1"), t("3", "3"), t("0.5", "0.5")], answer: 0,
          t("`%` donne le reste de la division : 7 = 2 × 3 + 1.", "`%` gives the remainder: 7 = 2 × 3 + 1.")),
    ]
)

// MARK: - 2. Chaînes

private let pythonStrings = Lesson(
    id: "py-02-strings",
    title: t("Le texte (chaînes)", "Text (strings)"),
    summary: t("Assembler et transformer du texte.", "Join and transform text."),
    explanation: t(
        """
        Du texte s'écrit entre guillemets : `"bonjour"` ou `'bonjour'`. C'est une **chaîne**.

        - `+` colle deux chaînes : `"Bon" + "jour"` → `"Bonjour"`
        - `len(texte)` donne le nombre de caractères (espaces compris)
        - `texte.capitalize()` met la première lettre en majuscule
        - une **f-string** insère des valeurs : `f"J'ai {age} ans"`
        """,
        """
        Text is written between quotes: `"hello"` or `'hello'`. It is a **string**.

        - `+` joins two strings: `"Hel" + "lo"` → `"Hello"`
        - `len(text)` gives the number of characters (spaces included)
        - `text.capitalize()` puts the first letter in uppercase
        - an **f-string** inserts values: `f"I am {age} years old"`
        """
    ),
    task: t(
        "Les variables `first` et `last` sont données en minuscules. Crée `full` qui vaut `\"Ada Lovelace\"` (chaque mot avec une majuscule, un espace entre les deux), puis `length`, le nombre de caractères de `full`.",
        "The variables `first` and `last` are given in lowercase. Create `full` equal to `\"Ada Lovelace\"` (each word capitalized, a space between them), then `length`, the number of characters in `full`."
    ),
    starterCode: t(
        "first = \"ada\"\nlast = \"lovelace\"\n\n# Crée full puis length\n",
        "first = \"ada\"\nlast = \"lovelace\"\n\n# Create full then length\n"
    ),
    checks: [
        LessonCheck("full == 'Ada Lovelace'", t("`full` vaut \"Ada Lovelace\".", "`full` is \"Ada Lovelace\".")),
        LessonCheck("length == 12", t("`length` vaut 12 (l'espace compte).", "`length` is 12 (the space counts).")),
        LessonCheck("first == 'ada' and last == 'lovelace'", t("`first` et `last` ne sont pas modifiées.", "`first` and `last` are not changed.")),
    ],
    hints: [
        t("Il faut une majuscule à chaque mot : une méthode des chaînes le fait.", "Each word needs a capital letter: a string method does it."),
        t("`first.capitalize()` donne `\"Ada\"`. N'oublie pas l'espace au milieu.", "`first.capitalize()` gives `\"Ada\"`. Don't forget the space in the middle."),
        t("Colle les morceaux avec `+` (ou une f-string), puis utilise `len(full)`.", "Join the pieces with `+` (or an f-string), then use `len(full)`."),
    ],
    solution: "first = \"ada\"\nlast = \"lovelace\"\nfull = first.capitalize() + \" \" + last.capitalize()\nlength = len(full)\n",
    quiz: [
        q("py-02-q1", t("Que vaut `len(\"chat\")` ?", "What is `len(\"cats\")`?"),
          [t("3", "3"), t("4", "4"), t("5", "5")], answer: 1,
          t("Il y a 4 caractères.", "There are 4 characters.")),
        q("py-02-q2", t("Que donne `\"ab\" * 3` ?", "What does `\"ab\" * 3` give?"),
          [t("Une erreur", "An error"), t("\"ab3\"", "\"ab3\""), t("\"ababab\"", "\"ababab\"")], answer: 2,
          t("Multiplier une chaîne par un nombre la répète.", "Multiplying a string by a number repeats it.")),
    ]
)

// MARK: - 3. Fonctions

private let pythonFunctions = Lesson(
    id: "py-03-functions",
    title: t("Les fonctions", "Functions"),
    summary: t("Écrire un bout de code réutilisable.", "Write reusable code."),
    explanation: t(
        """
        Une **fonction** regroupe du code sous un nom. On la définit avec `def`, ses **paramètres** entre parenthèses, et elle renvoie un résultat avec `return` :

        ```python
        def double(x):
            return x * 2

        double(5)   # 10
        ```

        Le code de la fonction est **indenté** (décalé de 4 espaces). `return` arrête la fonction et donne la valeur à celui qui l'a appelée.
        """,
        """
        A **function** groups code under a name. You define it with `def`, its **parameters** in parentheses, and it gives back a result with `return`:

        ```python
        def double(x):
            return x * 2

        double(5)   # 10
        ```

        The function's code is **indented** (shifted by 4 spaces). `return` stops the function and hands the value to the caller.
        """
    ),
    task: t(
        "Écris `square(n)` qui renvoie `n` au carré, et `average(a, b)` qui renvoie la moyenne de `a` et `b`.",
        "Write `square(n)` that returns `n` squared, and `average(a, b)` that returns the average of `a` and `b`."
    ),
    starterCode: t(
        "def square(n):\n    # renvoie n au carré\n    pass\n\n\ndef average(a, b):\n    # renvoie la moyenne de a et b\n    pass\n",
        "def square(n):\n    # return n squared\n    pass\n\n\ndef average(a, b):\n    # return the average of a and b\n    pass\n"
    ),
    checks: [
        LessonCheck("square(4) == 16 and square(-3) == 9", t("`square(4)` renvoie 16 et `square(-3)` renvoie 9.", "`square(4)` returns 16 and `square(-3)` returns 9.")),
        LessonCheck("square(0) == 0", t("`square(0)` renvoie 0.", "`square(0)` returns 0.")),
        LessonCheck("average(4, 8) == 6 and average(1, 2) == 1.5", t("`average(4, 8)` renvoie 6 et `average(1, 2)` renvoie 1.5.", "`average(4, 8)` returns 6 and `average(1, 2)` returns 1.5.")),
    ],
    hints: [
        t("Remplace `pass` par une ligne qui commence par `return`.", "Replace `pass` with a line that starts with `return`."),
        t("Le carré de n, c'est n multiplié par lui-même (ou `n ** 2`).", "n squared is n times itself (or `n ** 2`)."),
        t("La moyenne de deux nombres : on les additionne, puis on divise par 2. Attention aux parenthèses !", "The average of two numbers: add them, then divide by 2. Mind the parentheses!"),
    ],
    solution: "def square(n):\n    return n * n\n\n\ndef average(a, b):\n    return (a + b) / 2\n",
    quiz: [
        q("py-03-q1", t("Que renvoie une fonction sans `return` ?", "What does a function without `return` give back?"),
          [t("0", "0"), t("None", "None"), t("Une erreur", "An error")], answer: 1,
          t("Sans `return`, Python renvoie `None`, la valeur « rien ».", "Without `return`, Python gives back `None`, the \"nothing\" value.")),
        q("py-03-q2", t("Que vaut `1 + 2 / 2` ?", "What is `1 + 2 / 2`?"),
          [t("1.5", "1.5"), t("2.0", "2.0"), t("3", "3")], answer: 1,
          t("La division passe avant l'addition : 1 + 1.0 = 2.0. D'où les parenthèses pour une moyenne.", "Division comes before addition: 1 + 1.0 = 2.0. Hence the parentheses for an average.")),
    ]
)

// MARK: - 4. Conditions

private let pythonConditions = Lesson(
    id: "py-04-conditions",
    title: t("Les conditions", "Conditions"),
    summary: t("Faire des choix avec if, elif et else.", "Make choices with if, elif and else."),
    explanation: t(
        """
        `if` exécute un bloc seulement si une condition est vraie. `elif` teste une autre condition, `else` couvre tous les autres cas :

        ```python
        if note >= 10:
            print("reçu")
        elif note >= 8:
            print("rattrapage")
        else:
            print("recalé")
        ```

        Comparaisons : `==` (égal), `!=` (différent), `<`, `<=`, `>`, `>=`. On combine avec `and`, `or`, `not`.
        """,
        """
        `if` runs a block only when a condition is true. `elif` tests another condition, `else` covers every other case:

        ```python
        if grade >= 10:
            print("pass")
        elif grade >= 8:
            print("resit")
        else:
            print("fail")
        ```

        Comparisons: `==` (equal), `!=` (not equal), `<`, `<=`, `>`, `>=`. Combine them with `and`, `or`, `not`.
        """
    ),
    task: t(
        "Écris `sign(n)` qui renvoie `1` si `n` est positif, `-1` s'il est négatif et `0` s'il vaut zéro. Écris aussi `is_even(n)` qui renvoie `True` si `n` est pair, sinon `False`.",
        "Write `sign(n)` that returns `1` if `n` is positive, `-1` if it is negative and `0` if it is zero. Also write `is_even(n)` that returns `True` if `n` is even, otherwise `False`."
    ),
    starterCode: t(
        "def sign(n):\n    pass\n\n\ndef is_even(n):\n    pass\n",
        "def sign(n):\n    pass\n\n\ndef is_even(n):\n    pass\n"
    ),
    checks: [
        LessonCheck("sign(5) == 1 and sign(-2) == -1", t("`sign(5)` renvoie 1 et `sign(-2)` renvoie -1.", "`sign(5)` returns 1 and `sign(-2)` returns -1.")),
        LessonCheck("sign(0) == 0", t("`sign(0)` renvoie 0.", "`sign(0)` returns 0.")),
        LessonCheck("is_even(4) is True and is_even(7) is False and is_even(0) is True", t("`is_even` renvoie `True` pour 4 et 0, `False` pour 7.", "`is_even` returns `True` for 4 and 0, `False` for 7.")),
    ],
    hints: [
        t("Il y a trois cas pour `sign` : utilise `if`, `elif` et `else`.", "`sign` has three cases: use `if`, `elif` and `else`."),
        t("Un nombre est pair quand le reste de sa division par 2 vaut 0.", "A number is even when the remainder of dividing it by 2 is 0."),
        t("Le reste s'obtient avec `%`. Une comparaison comme `n % 2 == 0` vaut déjà `True` ou `False`.", "The remainder comes from `%`. A comparison like `n % 2 == 0` is already `True` or `False`."),
    ],
    solution: "def sign(n):\n    if n > 0:\n        return 1\n    elif n < 0:\n        return -1\n    else:\n        return 0\n\n\ndef is_even(n):\n    return n % 2 == 0\n",
    quiz: [
        q("py-04-q1", t("Quelle est la différence entre `=` et `==` ?", "What is the difference between `=` and `==`?"),
          [t("Aucune", "None"), t("`=` range une valeur, `==` compare", "`=` stores a value, `==` compares"), t("`==` range une valeur, `=` compare", "`==` stores a value, `=` compares")], answer: 1,
          t("`x = 3` donne la valeur 3 à x ; `x == 3` demande si x vaut 3.", "`x = 3` gives x the value 3; `x == 3` asks whether x is 3.")),
        q("py-04-q2", t("Que vaut `not (3 > 2)` ?", "What is `not (3 > 2)`?"),
          [t("True", "True"), t("False", "False"), t("Une erreur", "An error")], answer: 1,
          t("`3 > 2` est vrai, donc `not` donne `False`.", "`3 > 2` is true, so `not` gives `False`.")),
    ],
    difficulty: .beginner
)

// MARK: - 5. Boucles

private let pythonLoops = Lesson(
    id: "py-05-loops",
    title: t("Les boucles", "Loops"),
    summary: t("Répéter une action avec for et while.", "Repeat with for and while."),
    explanation: t(
        """
        `for` répète un bloc pour chaque valeur d'une suite. `range(a, b)` donne les nombres de `a` à `b - 1` :

        ```python
        total = 0
        for i in range(1, 4):   # 1, 2, 3
            total = total + i
        # total vaut 6
        ```

        `while` répète tant qu'une condition est vraie. Attention à bien la faire changer, sinon la boucle ne s'arrête jamais.
        """,
        """
        `for` repeats a block for each value of a sequence. `range(a, b)` gives the numbers from `a` to `b - 1`:

        ```python
        total = 0
        for i in range(1, 4):   # 1, 2, 3
            total = total + i
        # total is 6
        ```

        `while` repeats as long as a condition is true. Make sure it changes, or the loop never ends.
        """
    ),
    task: t(
        "Écris `sum_to(n)` qui renvoie 1 + 2 + … + n (et 0 si n vaut 0), et `factorial(n)` qui renvoie 1 × 2 × … × n (avec `factorial(0) == 1`). Utilise une boucle.",
        "Write `sum_to(n)` that returns 1 + 2 + … + n (and 0 when n is 0), and `factorial(n)` that returns 1 × 2 × … × n (with `factorial(0) == 1`). Use a loop."
    ),
    starterCode: t(
        "def sum_to(n):\n    total = 0\n    # ajoute chaque nombre de 1 à n\n    return total\n\n\ndef factorial(n):\n    pass\n",
        "def sum_to(n):\n    total = 0\n    # add each number from 1 to n\n    return total\n\n\ndef factorial(n):\n    pass\n"
    ),
    checks: [
        LessonCheck("sum_to(4) == 10 and sum_to(100) == 5050", t("`sum_to(4)` renvoie 10 et `sum_to(100)` renvoie 5050.", "`sum_to(4)` returns 10 and `sum_to(100)` returns 5050.")),
        LessonCheck("sum_to(0) == 0", t("`sum_to(0)` renvoie 0.", "`sum_to(0)` returns 0.")),
        LessonCheck("factorial(5) == 120 and factorial(1) == 1 and factorial(0) == 1", t("`factorial(5)` renvoie 120, `factorial(1)` et `factorial(0)` renvoient 1.", "`factorial(5)` returns 120, `factorial(1)` and `factorial(0)` return 1.")),
    ],
    hints: [
        t("Pour aller de 1 à n inclus, `range` doit s'arrêter à `n + 1`.", "To go from 1 to n included, `range` must stop at `n + 1`."),
        t("Dans la boucle, ajoute `i` au total à chaque tour.", "Inside the loop, add `i` to the total on each turn."),
        t("Pour la factorielle, pars de `result = 1` et multiplie au lieu d'additionner.", "For the factorial, start from `result = 1` and multiply instead of adding."),
    ],
    solution: "def sum_to(n):\n    total = 0\n    for i in range(1, n + 1):\n        total += i\n    return total\n\n\ndef factorial(n):\n    result = 1\n    for i in range(1, n + 1):\n        result *= i\n    return result\n",
    quiz: [
        q("py-05-q1", t("Combien de fois tourne `for i in range(3):` ?", "How many times does `for i in range(3):` run?"),
          [t("2", "2"), t("3", "3"), t("4", "4")], answer: 1,
          t("`range(3)` donne 0, 1 et 2 : trois tours.", "`range(3)` gives 0, 1 and 2: three turns.")),
        q("py-05-q2", t("Que fait `break` dans une boucle ?", "What does `break` do in a loop?"),
          [t("Il sort de la boucle", "It leaves the loop"), t("Il passe au tour suivant", "It skips to the next turn"), t("Il arrête le programme", "It stops the program")], answer: 0,
          t("`break` sort de la boucle ; `continue` passe au tour suivant.", "`break` leaves the loop; `continue` skips to the next turn.")),
    ]
)

// MARK: - 6. Listes

private let pythonLists = Lesson(
    id: "py-06-lists",
    title: t("Les listes", "Lists"),
    summary: t("Ranger plusieurs valeurs dans l'ordre.", "Keep several values in order."),
    explanation: t(
        """
        Une **liste** range des valeurs dans l'ordre, entre crochets : `notes = [12, 8, 15]`.

        - `notes[0]` est le premier élément (on compte à partir de 0)
        - `notes.append(10)` ajoute à la fin
        - `len(notes)` donne la taille
        - `for n in notes:` parcourt les éléments un par un
        """,
        """
        A **list** keeps values in order, between square brackets: `scores = [12, 8, 15]`.

        - `scores[0]` is the first item (counting starts at 0)
        - `scores.append(10)` adds at the end
        - `len(scores)` gives the size
        - `for s in scores:` goes through the items one by one
        """
    ),
    task: t(
        "Écris `evens(numbers)` qui renvoie une nouvelle liste avec seulement les nombres pairs (dans le même ordre), et `biggest(numbers)` qui renvoie le plus grand nombre **sans utiliser `max`** (la liste n'est jamais vide).",
        "Write `evens(numbers)` that returns a new list with only the even numbers (same order), and `biggest(numbers)` that returns the largest number **without using `max`** (the list is never empty)."
    ),
    starterCode: t(
        "def evens(numbers):\n    result = []\n    # garde seulement les nombres pairs\n    return result\n\n\ndef biggest(numbers):\n    pass\n",
        "def evens(numbers):\n    result = []\n    # keep only the even numbers\n    return result\n\n\ndef biggest(numbers):\n    pass\n"
    ),
    checks: [
        LessonCheck("evens([1, 2, 3, 4, 6]) == [2, 4, 6] and evens([1, 3]) == []", t("`evens([1, 2, 3, 4, 6])` renvoie `[2, 4, 6]` et `evens([1, 3])` renvoie `[]`.", "`evens([1, 2, 3, 4, 6])` returns `[2, 4, 6]` and `evens([1, 3])` returns `[]`.")),
        LessonCheck("biggest([3, 9, 2]) == 9 and biggest([-5, -1, -8]) == -1", t("`biggest([3, 9, 2])` renvoie 9 et `biggest([-5, -1, -8])` renvoie -1.", "`biggest([3, 9, 2])` returns 9 and `biggest([-5, -1, -8])` returns -1.")),
        LessonCheck("'max(' not in __source__", t("`biggest` n'utilise pas `max`.", "`biggest` does not use `max`.")),
    ],
    hints: [
        t("Parcours la liste avec `for n in numbers:` et teste chaque nombre.", "Go through the list with `for n in numbers:` and test each number."),
        t("Pour `evens`, utilise `result.append(n)` quand `n % 2 == 0`.", "For `evens`, use `result.append(n)` when `n % 2 == 0`."),
        t("Pour `biggest`, pars du premier élément `numbers[0]` et remplace-le dès que tu trouves plus grand. Ne pars pas de 0 : les nombres peuvent être négatifs.", "For `biggest`, start from the first item `numbers[0]` and replace it whenever you find a larger one. Don't start from 0: numbers can be negative."),
    ],
    solution: "def evens(numbers):\n    result = []\n    for n in numbers:\n        if n % 2 == 0:\n            result.append(n)\n    return result\n\n\ndef biggest(numbers):\n    best = numbers[0]\n    for n in numbers:\n        if n > best:\n            best = n\n    return best\n",
    quiz: [
        q("py-06-q1", t("Avec `l = [4, 7, 9]`, que vaut `l[1]` ?", "With `l = [4, 7, 9]`, what is `l[1]`?"),
          [t("4", "4"), t("7", "7"), t("9", "9")], answer: 1,
          t("On compte à partir de 0 : `l[0]` vaut 4, `l[1]` vaut 7.", "Counting starts at 0: `l[0]` is 4, `l[1]` is 7.")),
        q("py-06-q2", t("Que vaut `l[-1]` avec `l = [4, 7, 9]` ?", "What is `l[-1]` with `l = [4, 7, 9]`?"),
          [t("Une erreur", "An error"), t("4", "4"), t("9", "9")], answer: 2,
          t("Un index négatif compte depuis la fin : `-1` est le dernier élément.", "A negative index counts from the end: `-1` is the last item.")),
    ],
    difficulty: .beginner
)

// MARK: - 7. Dictionnaires

private let pythonDictionaries = Lesson(
    id: "py-07-dicts",
    title: t("Les dictionnaires", "Dictionaries"),
    summary: t("Associer des clés à des valeurs.", "Map keys to values."),
    explanation: t(
        """
        Un **dictionnaire** associe des **clés** à des **valeurs**, entre accolades :

        ```python
        stock = {"pomme": 3, "poire": 5}
        stock["pomme"]          # 3
        stock["kiwi"] = 2       # ajoute une clé
        "poire" in stock        # True
        stock.get("prune", 0)   # 0 : valeur par défaut si la clé manque
        ```

        `for cle, valeur in stock.items():` parcourt les paires.
        """,
        """
        A **dictionary** maps **keys** to **values**, between curly braces:

        ```python
        stock = {"apple": 3, "pear": 5}
        stock["apple"]          # 3
        stock["kiwi"] = 2       # adds a key
        "pear" in stock         # True
        stock.get("plum", 0)    # 0: default value when the key is missing
        ```

        `for key, value in stock.items():` goes through the pairs.
        """
    ),
    task: t(
        "Écris `count_letters(word)` qui renvoie un dictionnaire {lettre: nombre d'apparitions}. Écris aussi `total_price(cart, prices)` : `cart` associe un article à une quantité, `prices` un article à son prix ; renvoie le prix total.",
        "Write `count_letters(word)` that returns a dictionary {letter: number of occurrences}. Also write `total_price(cart, prices)`: `cart` maps an item to a quantity, `prices` maps an item to its price; return the total price."
    ),
    starterCode: t(
        "def count_letters(word):\n    counts = {}\n    # compte chaque lettre\n    return counts\n\n\ndef total_price(cart, prices):\n    pass\n",
        "def count_letters(word):\n    counts = {}\n    # count each letter\n    return counts\n\n\ndef total_price(cart, prices):\n    pass\n"
    ),
    checks: [
        LessonCheck("count_letters('banana') == {'b': 1, 'a': 3, 'n': 2}", t("`count_letters('banana')` renvoie `{'b': 1, 'a': 3, 'n': 2}`.", "`count_letters('banana')` returns `{'b': 1, 'a': 3, 'n': 2}`.")),
        LessonCheck("count_letters('') == {}", t("`count_letters('')` renvoie un dictionnaire vide.", "`count_letters('')` returns an empty dictionary.")),
        LessonCheck("abs(total_price({'pen': 3, 'book': 1}, {'pen': 1.5, 'book': 12.0}) - 16.5) < 1e-9", t("`total_price({'pen': 3, 'book': 1}, {'pen': 1.5, 'book': 12.0})` renvoie 16.5.", "`total_price({'pen': 3, 'book': 1}, {'pen': 1.5, 'book': 12.0})` returns 16.5.")),
    ],
    hints: [
        t("Parcours le mot lettre par lettre avec `for letter in word:`.", "Go through the word letter by letter with `for letter in word:`."),
        t("`counts.get(letter, 0) + 1` donne le nouveau nombre, que la lettre soit déjà là ou non.", "`counts.get(letter, 0) + 1` gives the new count, whether the letter is already there or not."),
        t("Pour le total : pour chaque article du panier, ajoute quantité × prix.", "For the total: for each item in the cart, add quantity × price."),
    ],
    solution: "def count_letters(word):\n    counts = {}\n    for letter in word:\n        counts[letter] = counts.get(letter, 0) + 1\n    return counts\n\n\ndef total_price(cart, prices):\n    total = 0\n    for item, quantity in cart.items():\n        total += quantity * prices[item]\n    return total\n",
    quiz: [
        q("py-07-q1", t("Que se passe-t-il avec `d[\"x\"]` si la clé `\"x\"` n'existe pas ?", "What happens with `d[\"x\"]` when the key `\"x\"` does not exist?"),
          [t("Ça renvoie None", "It returns None"), t("Une erreur KeyError", "A KeyError"), t("Ça renvoie 0", "It returns 0")], answer: 1,
          t("Les crochets lèvent `KeyError` ; `d.get(\"x\")` renverrait `None`.", "Square brackets raise `KeyError`; `d.get(\"x\")` would return `None`.")),
        q("py-07-q2", t("Que donne `len({\"a\": 1, \"b\": 2})` ?", "What does `len({\"a\": 1, \"b\": 2})` give?"),
          [t("2", "2"), t("4", "4"), t("3", "3")], answer: 0,
          t("`len` compte les clés : il y en a 2.", "`len` counts the keys: there are 2.")),
    ],
    difficulty: .intermediate
)

// MARK: - 8. Erreurs

private let pythonErrors = Lesson(
    id: "py-08-errors",
    title: t("Gérer les erreurs", "Handling errors"),
    summary: t("Rattraper une erreur avec try et except.", "Catch an error with try and except."),
    explanation: t(
        """
        Quand une opération échoue, Python lève une **exception** (par exemple `ZeroDivisionError` ou `ValueError`). Sans précaution, le programme s'arrête.

        `try` / `except` permet de la rattraper :

        ```python
        try:
            n = int("abc")
        except ValueError:
            n = 0
        ```

        Rattrape seulement l'erreur que tu attends : un `except:` sans nom cache aussi les vrais bugs.
        """,
        """
        When an operation fails, Python raises an **exception** (for example `ZeroDivisionError` or `ValueError`). Without care, the program stops.

        `try` / `except` lets you catch it:

        ```python
        try:
            n = int("abc")
        except ValueError:
            n = 0
        ```

        Only catch the error you expect: a bare `except:` also hides real bugs.
        """
    ),
    task: t(
        "Écris `safe_divide(a, b)` qui renvoie `a / b`, ou `None` si `b` vaut 0. Écris `to_int(text)` qui convertit le texte en entier avec `int`, ou renvoie `0` si ce n'est pas un nombre.",
        "Write `safe_divide(a, b)` that returns `a / b`, or `None` when `b` is 0. Write `to_int(text)` that turns the text into an integer with `int`, or returns `0` when it is not a number."
    ),
    starterCode: t(
        "def safe_divide(a, b):\n    pass\n\n\ndef to_int(text):\n    pass\n",
        "def safe_divide(a, b):\n    pass\n\n\ndef to_int(text):\n    pass\n"
    ),
    checks: [
        LessonCheck("safe_divide(10, 4) == 2.5", t("`safe_divide(10, 4)` renvoie 2.5.", "`safe_divide(10, 4)` returns 2.5.")),
        LessonCheck("safe_divide(1, 0) is None", t("`safe_divide(1, 0)` renvoie `None` sans planter.", "`safe_divide(1, 0)` returns `None` without crashing.")),
        LessonCheck("to_int('42') == 42 and to_int('abc') == 0 and to_int('-7') == -7", t("`to_int('42')` renvoie 42, `to_int('-7')` renvoie -7 et `to_int('abc')` renvoie 0.", "`to_int('42')` returns 42, `to_int('-7')` returns -7 and `to_int('abc')` returns 0.")),
    ],
    hints: [
        t("Mets l'opération risquée dans un bloc `try:`.", "Put the risky operation inside a `try:` block."),
        t("Diviser par zéro lève `ZeroDivisionError` ; `int(\"abc\")` lève `ValueError`.", "Dividing by zero raises `ZeroDivisionError`; `int(\"abc\")` raises `ValueError`."),
        t("Dans le bloc `except ...:`, renvoie la valeur de secours (`None` ou `0`).", "In the `except ...:` block, return the fallback value (`None` or `0`)."),
    ],
    solution: "def safe_divide(a, b):\n    try:\n        return a / b\n    except ZeroDivisionError:\n        return None\n\n\ndef to_int(text):\n    try:\n        return int(text)\n    except ValueError:\n        return 0\n",
    quiz: [
        q("py-08-q1", t("Quelle erreur lève `int(\"3.5\")` ?", "Which error does `int(\"3.5\")` raise?"),
          [t("ValueError", "ValueError"), t("TypeError", "TypeError"), t("Aucune, ça donne 3", "None, it gives 3")], answer: 0,
          t("`int` ne lit pas un texte à virgule : c'est une `ValueError`. `int(3.5)` (un nombre) donnerait 3.", "`int` can't read a decimal text: it's a `ValueError`. `int(3.5)` (a number) would give 3.")),
        q("py-08-q2", t("Quand le bloc `finally` s'exécute-t-il ?", "When does the `finally` block run?"),
          [t("Seulement s'il y a une erreur", "Only when there is an error"), t("Seulement s'il n'y a pas d'erreur", "Only when there is no error"), t("Toujours", "Always")], answer: 2,
          t("`finally` s'exécute dans tous les cas : pratique pour fermer un fichier.", "`finally` always runs: handy to close a file.")),
    ],
    difficulty: .intermediate
)
