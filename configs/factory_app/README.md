This folder contains the public key used by the API Gateway to verify request body signatures from the Factory app.

- File: `public_key.pem` (Ed25519 public key in PEM format)
- Private Key: NOT stored here. Generate and store privately, e.g. `hypergraph_meta_cluster_bundle/seed-key-bundle/factory_app_private_key.pem` (gitignored).

Generation (via script):

  npm run keys:gen

This runs `scripts/keys/gen-factory-app-ed25519.mjs` which writes:

- `hypergraph_meta_cluster_bundle/configs/factory_app/public_key.pem`
- `hypergraph_meta_cluster_bundle/seed-key-bundle/factory_app_private_key.pem`

Deploy notes:

- The API Gateway container copies `configs/factory_app` into `/app/configs/factory_app` so `src/main.py` can load the public key.
- The Factory app must load the Ed25519 private key PEM string into `HYPERGRAPH_SIGNING_PRIVATE_KEY_PEM`.

Factory app integration (Hypergraph Lab):

- Base path: `/api/v1/hypergraph-lab` (API Gateway)
- Consent payload (required for all lab endpoints):
  - `token` (string)
  - `peers` (array of peer ids)
  - `threshold` (integer, minimum peer approvals)
  - `authority` (optional object: `{ name, signature }`)
- Endpoints:
  - `POST /differentiate` → calculus proposition inference + symbolic derivative.
  - `POST /ethos-assess` → ethics spectrum + archetype weighting.
  - `POST /threat-eval` → threat label + signal scores.
  - `POST /phoneme-graph` → Latin grapheme/phoneme hypernode graph.
  - `POST /intent-modulation` → intent modulation, pitch/syncopation, decoherent mask.
  - `POST /speech` → local speech stub (phoneme timeline).
  - `POST /algae` → algae agent simulation (genetic + phenotype + hypergraph).
  - `POST /algea` → alias of algae (acuity agent variant).

Example payload (shortened):

```
{
  "expression": "sin(x) + x^2",
  "variable": "x",
  "consent": {
    "token": "lab-epoch-001",
    "peers": ["peer-a", "peer-b"],
    "threshold": 2
  }
}
```
