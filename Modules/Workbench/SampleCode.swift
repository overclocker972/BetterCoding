/// Documents de démonstration créés au premier lancement.
enum SampleCode {
    static let html = """
    <!DOCTYPE html>
    <html lang="fr">
    <head>
      <meta charset="utf-8">
      <title>Ma page</title>
      <style>
        body { font-family: -apple-system, sans-serif; margin: 0; padding: 40px;
               background: linear-gradient(135deg, #1e1b4b, #0f766e); color: white; min-height: 100vh; }
        .carte { background: rgba(255,255,255,.12); border-radius: 20px; padding: 28px; max-width: 420px;
                 backdrop-filter: blur(20px); box-shadow: 0 20px 50px rgba(0,0,0,.3); }
        h1 { margin-top: 0; }
        button { font-size: 16px; padding: 10px 18px; border: 0; border-radius: 12px; cursor: pointer; }
      </style>
    </head>
    <body>
      <div class="carte">
        <h1>Bonjour 👋</h1>
        <p>Modifie ce texte : l'aperçu se met à jour pendant que tu tapes.</p>
        <p>⌥-clic sur un élément de l'aperçu pour retrouver sa ligne de code.</p>
        <input placeholder="Ton prénom…">
        <button id="bouton">Clique-moi</button>
        <p id="compteur">0 clic</p>
      </div>
      <script>
        let clics = 0;
        document.getElementById("bouton").addEventListener("click", () => {
          clics += 1;
          document.getElementById("compteur").textContent = clics + " clic" + (clics > 1 ? "s" : "");
          console.log("Clic numéro", clics);
        });
      </script>
    </body>
    </html>

    """

    static let python = """
    # L'aperçu montre le dessin turtle, les graphiques et les variables en direct.
    import turtle

    t = turtle.Turtle()
    turtle.bgcolor("#0f172a")
    couleurs = ["#f472b6", "#a78bfa", "#60a5fa", "#34d399", "#facc15"]

    for i in range(60):
        t.pencolor(couleurs[i % len(couleurs)])
        t.width(2)
        t.forward(i * 4)
        t.left(59)

    total = sum(range(1, 11))
    print(f"Somme de 1 à 10 : {total}")

    """
}
