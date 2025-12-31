# Exosys-K Factory App Integration Directive

Goal: port the semantic playground, hypergraph lab, ecosystem, and Giulia Heart minting flows into the Factory app on exosys-k with minimal UI surface area, evidence-first analytics, and consent gating.

## Ethos Alignment (Factory)
- Safer-by-design: explicit consent, provenance logging, reversible actions.
- Evidence-first: show uncertainty, anomalies, and derived signals.
- Minimalism: small UI surface, composable panels, no decorative noise.
- Collective intelligence: peer gating and quorum for sensitive lab actions.

## Services to Port
1) Semantic Lab (language analytics)
2) Hypergraph Lab (consent-gated inference + ethos)
3) Ecosystem Lab (WebGL field + agent configuration)
4) Giulia Heart (ERC721 minting)

## Network + Auth
- Factory app calls API Gateway on `factory_default` network.
- Signed requests using `X-Signature` and Ed25519 (see `configs/factory_app/README.md`).
- Authentication uses existing Factory session token and API gateway auth header.

## API Endpoints
Semantic Lab:
- `POST /api/v1/semantic/playground`
  - body: `{ text, series?, context? }`
  - returns: zipf/style/idiom/anagram clusters + root logic + propositions + syllogisms + topologic signature + time-series anomalies.

Hypergraph Lab:
- `POST /api/v1/hypergraph-lab/differentiate`
- `POST /api/v1/hypergraph-lab/ethos-assess`
- `POST /api/v1/hypergraph-lab/threat-eval`
- `POST /api/v1/hypergraph-lab/intent-modulation`
- `POST /api/v1/hypergraph-lab/phoneme-graph`
- `POST /api/v1/hypergraph-lab/speech`
- `POST /api/v1/hypergraph-lab/algae`
- `POST /api/v1/hypergraph-lab/algea`
  - all require `consent: { token, peers[], threshold, authority? }`.

Giulia Heart:
- `POST /api/ledger/giulia/mint`
  - body: `{ seed, to?, meta? }`
  - returns: `{ tx, tokenId, mock }`.

## UI Modules (Factory App)
- Semantic Playground
  - Text + time-series input.
  - Results: Zipf slope, idiom/anagram clusters, proposition graph, anomaly bands.
- Hypergraph Lab
  - Consent gate panel.
  - Differentiation + ethos + threat panels as collapsible cards.
- Ecosystem Lab
  - WebGL field viewport; seed + archetype controls.
  - Agent metadata summary + acuity score.
- Giulia Heart
  - WebGL heart preview + profile render.
  - Mint form with recipient and seed pairing.

## Data Contract (Events)
- `semantic.playground` telemetry: summary of anomaly score + root logic size.
- `hyperlab.*` events: consent token hash, thresholds, result summary.
- `ledger.giulia.mint`: tx hash + tokenId + seed hash.

## Deployment Notes
- Ensure Factory app loads `configs/factory_app/public_key.pem` for signature checks.
- `GIULIA_CONTRACT` + `GIULIA_ABI_PATH` must be set in `ledger-bridge` on exosys-k.
- Place Factory app pages under `/labs/semantic`, `/labs/hypergraph`, `/labs/ecosystem`, `/labs/giulia`.

## Validation
- Use a signed request to `/api/v1/semantic/playground` with a known text sample.
- Verify consent gating rejects insufficient peer list for hypergraph lab endpoints.
- Mint a Giulia token to a test address; check `tokenId` response.

## Rollout Phases
1) Wire API gateway routes into Factory app client.
2) Add semantic + hypergraph lab panels.
3) Add Ecosystem + Giulia WebGL surfaces.
4) Enable minting only after signature checks and contract availability.
