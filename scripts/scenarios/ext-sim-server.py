#!/usr/bin/env python3
"""
MiniSOC-Lab / Solaris - Hote externe simule (destination non referencee).

Tourne dans un conteneur jetable attache au reseau du lab a l'adresse
10.200.99.10 (hors HOME_NET et hors REFERENCED_NET du point de vue de Suricata,
donc "destination non referencee" au sens du tableau 15ter du rapport).

- GET  /eicar.com.txt  -> renvoie la signature de test EICAR en clair
                          (declenche la signature IDS 9200001, scenario malware)
- POST / PUT  (tout)   -> accepte le corps (declenche 9200011 "envoi sortant",
                          et, si le corps contient "confidentiel" ou un NIR,
                          9200020 / 9200021 DLP, scenario exfiltration)

Aucun fichier n'est reellement stocke : l'hote ne sert qu'a faire transiter le
trafic devant la sonde. Messages sans accents.
"""
import http.server

EICAR = (
    r"X5O!P%@AP[4\PZX54(P^)7CC)7}$EICAR-STANDARD-ANTIVIRUS-TEST-FILE!$H+H*"
).encode()


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt, *args):
        print("ext-sim", self.address_string(), fmt % args, flush=True)

    def do_GET(self):
        body = EICAR if "eicar" in self.path.lower() else b"ext-sim: OK\n"
        self.send_response(200)
        self.send_header("Content-Type", "application/octet-stream")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _drain(self):
        length = int(self.headers.get("Content-Length", 0) or 0)
        if length:
            self.rfile.read(length)
        self.send_response(200)
        self.send_header("Content-Length", "0")
        self.end_headers()

    do_POST = _drain
    do_PUT = _drain


if __name__ == "__main__":
    http.server.HTTPServer(("0.0.0.0", 80), Handler).serve_forever()
