"""Moteur MLX de BetterCoding : un processus qui reste ouvert et répond aux demandes.

Lancé par l'app avec : python3 -I mlx_worker.py <dossier site-packages de mlx-lm>

Entrée (une ligne JSON par message) :
  {"id": 1, "model": "/chemin/du/dossier", "system": "...", "prompt": "...",
   "max_tokens": 512, "temperature": 0.2}
  {"cmd": "stop", "id": 1}        arrête la génération n° 1
  {"cmd": "unload"}               libère le modèle chargé
Sortie (une ligne JSON par message) :
  {"ready": true}                 au démarrage, une fois MLX importé
  {"id": 1, "t": "morceau"}       texte produit
  {"id": 1, "done": true}         fin normale (ou arrêt demandé)
  {"id": 1, "error": "..."}       erreur
"""
import json
import os
import queue
import sys
import threading

if len(sys.argv) > 1:
    sys.path.insert(0, sys.argv[1])

os.environ.setdefault("HF_HUB_OFFLINE", "1")
os.environ.setdefault("TRANSFORMERS_OFFLINE", "1")
os.environ.setdefault("TRANSFORMERS_VERBOSITY", "error")
os.environ.setdefault("TOKENIZERS_PARALLELISM", "false")

# Le canal de réponse est une copie de la sortie standard ; ce que les bibliothèques
# écrivent avec print() part dans la sortie d'erreur pour ne pas casser le JSON.
_out = os.fdopen(os.dup(1), "w", encoding="utf-8", buffering=1)
os.dup2(2, 1)
sys.stdout = sys.stderr
_out_lock = threading.Lock()


def send(message):
    with _out_lock:
        _out.write(json.dumps(message, ensure_ascii=False) + "\n")
        _out.flush()


requests = queue.Queue()
stopped = set()
stopped_lock = threading.Lock()


def read_input():
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            message = json.loads(line)
        except ValueError:
            continue
        if message.get("cmd") == "stop":
            with stopped_lock:
                stopped.add(message.get("id"))
        else:
            requests.put(message)
    requests.put(None)


def is_stopped(request_id):
    with stopped_lock:
        return request_id in stopped


def main():
    try:
        import mlx.core as mx
        from mlx_lm import load, stream_generate
        from mlx_lm.sample_utils import make_sampler
    except Exception as error:  # noqa: BLE001
        send({"fatal": "import: %s" % error})
        return
    threading.Thread(target=read_input, daemon=True).start()
    send({"ready": True})

    loaded_path, model, tokenizer = None, None, None
    while True:
        request = requests.get()
        if request is None:
            return
        if request.get("cmd") == "unload":
            loaded_path, model, tokenizer = None, None, None
            mx.clear_cache()
            continue
        request_id = request.get("id")
        try:
            path = request["model"]
            if path != loaded_path:
                loaded_path, model, tokenizer = None, None, None
                mx.clear_cache()
                model, tokenizer = load(path)
                loaded_path = path
            messages = []
            if request.get("system"):
                messages.append({"role": "system", "content": request["system"]})
            messages.append({"role": "user", "content": request.get("prompt", "")})
            if getattr(tokenizer, "chat_template", None):
                prompt = tokenizer.apply_chat_template(messages, add_generation_prompt=True)
            else:
                prompt = "\n\n".join(m["content"] for m in messages)
            sampler = make_sampler(temp=float(request.get("temperature") or 0.0))
            for response in stream_generate(model, tokenizer, prompt,
                                            max_tokens=int(request.get("max_tokens") or 1024),
                                            sampler=sampler):
                if is_stopped(request_id):
                    break
                if response.text:
                    send({"id": request_id, "t": response.text})
            send({"id": request_id, "done": True})
        except Exception as error:  # noqa: BLE001
            send({"id": request_id, "error": "%s: %s" % (type(error).__name__, error)})
        finally:
            with stopped_lock:
                stopped.discard(request_id)


if __name__ == "__main__":
    main()
