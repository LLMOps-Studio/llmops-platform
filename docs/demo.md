# Demo: one agent from the first version to production

This script shows the full product in approximately 15 minutes. It uses a
real local model (llama3.2:3b). No data goes out of the machine.

## 1. Before the demo

1. Start the stack and load the sample data:

   ```bash
   make clean CONFIRM=yes && make up && make demo
   ```

   `make demo` pulls llama3.2:3b (approximately 2 GB, one time) and adds:

   | Item | Value |
   |---|---|
   | Team | `support`, with the team project `support` (Customer Support) |
   | Lead | `lena` (password: `STUDIO_DEMO_PASSWORD`, default `demo-password-1`) |
   | Viewer | `vic` (same password) |
   | Agents | `support/refund-bot` (v1, v2), `support/ticket-triage` (no versions) |

2. Get the admin password: `STUDIO_ADMIN_PASSWORD` in `secrets/studio.env`.
3. Open http://localhost:5173.

> Do not use the demo passwords outside a local demo.

### On a small machine: use a Groq model

A 3B model on a CPU needs minutes for each lab step. On a machine with
less than 16 GB RAM and no GPU, use a free Groq model. The prompts and
answers then go to api.groq.com.

1. Get a free API key: https://console.groq.com/keys.
2. Add the key to `.env`: `GROQ_API_KEY=<your key>`.
3. Start the stack without the local Ollama and load the sample data:

   ```bash
   make up-groq && make demo-groq
   ```

   | Setting | Value |
   |---|---|
   | Model of the demo versions | `groq-qwen3.8-27b` (`GROQ_MODEL`) |
   | Default and judge model of the labs | the same model |
   | Egress | api.groq.com only (`EGRESS_MODE=allowlist`) |
   | Requests | 30 per minute (free tier); the gateway spaces them |

4. In each lab, select `groq-qwen3.8-27b` as the model.

On this model, v1 fails the gate and v2 passes it, as on llama3.2:3b.
A gate run takes approximately 3 minutes because of the request limit.

## 2. The script

| Step | Do this | Show this |
|---|---|---|
| 1. Cold start | Run `make up`. Open the UI. | All services start with one command. The top bar shows `local-only`: no data goes out. |
| 2. Sign in, documentation | Sign in as `admin`. Then click **?** → **Documentation** → **Words**. | **Fleet** opens first. Its setup list ("Setup 1 of 5") ticks steps from real data. The documentation tells what each word means (Wilson, p95). |
| 3. Team, users, agent, version | **Operate** → **Teams** → **Customer Support**: see the team with `lena` (lead) and `vic` (viewer). In the header, select the project **Customer Support**. **Agents**: register `support/demo-bot` (chat). On its page, create a version. | A version is a model plus a prompt. The same spec gives the same version (content hash). |
| 4. Labs | **Build** → **Labs**. Open each lab. Do one job in each (see section 3). | Each lab is a separate service, a Studio node, and has its own API docs. |
| 5. Datasets, Prompts | **Data** → **Datasets** → **Built-in suites**: `suites/chat.jsonl`, 40 items, sha256, used by `chat@1`. **Prompts**: `refund-answer` with versions 1 and 2, and the agent versions that use each. | The dataset hash goes into each gate report. A changed file makes old results stale. |
| 5b. Your golden set | **Datasets**: upload a JSONL file with `question` and `label` (check for suite `chat`). Edit a row, add a note, **Save as new version**. On an agent page, **Settings** → **Gate settings** → **Edit**: pick the dataset and its version 2. Then **Gates** → **Run gate**. | Every edit is a new version with its own sha256; version 1 does not change. The gate uses the agent's dataset. Fewer rows than the suite minimum give NOT ENOUGH DATA, not a PASS. |
| 6. Gate: v1 FAIL, v2 PASS | `support/refund-bot` → v1 → suite `chat` → **Run gate**. Then the same for v2. | v1 answers "no" every time: 29/40, lower bound about 0.57 < 0.70 → **FAIL**. v2 states the policy in steps: 36/40, lower bound about 0.77 → **PASS**. Each run takes approximately 1 minute. |
| 7. Promotion | Sign in as `lena`. v1: **Make candidate** → **Promote to production**, write a decision note, **Confirm**: refused. v2: same steps: accepted. The version shows the decision and its note, and an **Export** card (YAML, JSON, Python, curl). | Only a version with a PASS gate goes to production. The refusal names the gate. The note stays with the version. |
| 7b. Compare | On the agent page, open **Versions**. Choose v1 and v2 and click **Compare versions**. | The spec fields that differ and the results of the two gates side by side. |
| 8. Studio | On the gate run page, click **Open in Studio**. Then open a lab and click **Open as Studio node**. | The gate is an ordinary workflow. Lab nodes go into the same canvas. |
| 8b. Saved workflows | In Studio, click **Save**, write a note and run. Change a setting (Ctrl+Z undoes it), save again as v2 and run. Open **Runs**, choose the two runs and click **Compare**. | A saved workflow has versions. The compare page shows the changed setting and the results of the two runs side by side. |
| 8b2. RAG as steps | In Studio, add `dataset_loader` (questions), `retrieve` (a corpus version, chunk size, top-k), `model_ref`, `prompt_template` with `{context}` and `{question}`, `generate` and `faithfulness`. Pick the judge model in `faithfulness`. Save and run. | Each step is a node. The faithfulness rate has its interval. The judge tokens show apart from the model under test. |
| 8c. Speed and tokens | Open the gate run of v2 from step 6. | **Speed and tokens**: latency p50/p95, time to first token, tokens per second, and the tokens of each model. With a price on the **Providers** page (**Operate** → **System**, admin), the cost too. |
| 8d. Code reviewer gate | **Agents**: register `support/reviewer` (code). Create a version with a model and team rules as the prompt. **Run gate**. | Suite `code`: the review lab reviews 50 snippets. **Security recall** and **Finding precision** with their intervals. |
| 9. Observability, egress | Open **Operate** → **Observability**. Then send a call to a remote model (command below the table). | Latency p50/p95/p99 with n per key and model, from the gateway. The remote call gets HTTP 403: in local-only mode no data leaves the machine. |
| 9b. Providers | Sign in as `admin`. Open **Operate** → **System** → **Providers**. | The API key status of each provider (the key itself is never shown), the egress allowlist and the token prices. A change goes to the audit log. |
| 10. Viewer access | Sign in as `vic`. Select the project **Customer Support**. | The viewer sees the fleet and the reports. There are no Run gate, Promote or Register buttons in the team project. |
| 11. A second project | Sign in as a user with no team. **Operate** → **Projects** → **New project**: `docs-rag`. Use the project picker in the header to go between the personal project and `docs-rag`. Upload a dataset `golden` in both. | Each page (Fleet, Agents, Gates, Datasets, Prompts, Studio, Runs) shows only the selected project. The same name in two projects is not a conflict. The link has `?project=`: a reload or a shared link opens the same project. A team project is visible only to the members of its team. |
| 12. Agent datasets | Open an agent of `docs-rag` and run a gate. Open its **Datasets** tab. Click **Create and use**. | The tab shows each dataset version that the gates read, with its sha256, the number of gates and the last verdict. The new golden set is a copy of the suite's dataset; the next gate reads it. |
| 13. Golden set rows from traces | **Data** → **Datasets** → **From production**. Upload `docs/samples/langfuse-traces.json` (format Langfuse). **Fields of**: suite `chat`; `question` ← `last_user`, `label` ← `metadata.expected`. **Make candidates**. Fill the empty label of one row, reject a bad row, select the rest and add them to the dataset `golden`. | The candidates are not in a dataset until you accept them. A row without an expected answer cannot be accepted. The accepted rows are one new version of the dataset. The same trace uploaded again does not make a candidate again. OTel (OTLP JSON) and JSONL files work the same way. |

The remote call of step 9:

```bash
KEY=$(sed -n 's/^LLM_API_KEY=//p' gateway/keys/admin.env)
curl -s -o /dev/null -w '%{http_code}\n' localhost:8080/v1/chat/completions \
  -H "Authorization: Bearer $KEY" -H 'content-type: application/json' \
  -d '{"model":"claude-haiku","messages":[{"role":"user","content":"ping"}]}'
# 403
```

`make egress-test` is the full check: it starts the stack on a network without internet access. It restarts the stack, so do not run it during the demo.

## 3. One job in each lab

| Lab | Job | Expected result |
|---|---|---|
| RAG | Choose `llama3.2:3b`. Keep the sample policy text, or pick a **Saved corpus** version (upload one on **Datasets**). Click **Run grid**. | Two configurations, a best configuration, p50/p95 and the trade-off chart. A second run on the same text and chunk settings does not embed the chunks again. |
| Prompt | Click **Run 5×**. | "5 / 5 identical" (or fewer: determinism). |
| Schema | Click **Extract**. Then click **Empty-input probe**. | `Dana Kim`, `high`, `ORD-88213`. The probe shows the refusal rate with its interval: a 3B model invents data. |
| Memory | Send "My name is Elif and I live in Izmir." Then ask "Where do I live?". Click **Wrong** on a bad answer, then **Add to golden set**. | The fact shows under **Long-term memory writes**. The answer names Izmir. The bad turn is a row of a dataset version on **Datasets**. |
| Review | Click **Run review** on the sample code. | A finding on line 4: SQL injection (bandit B608, source `bandit`). Rows with source `model` are issues that the one model call added. The summary starts with the most severe issue. |

## 4. If something goes wrong

| Problem | Cause | Fix |
|---|---|---|
| A lab page says "does not answer" | The lab container did not start. | `docker compose ps`, then `docker compose logs <lab>`. |
| The model list is empty | The gateway is not ready. | Wait 30 seconds, then reload. |
| The gate stays in "running" | No worker took the run. | `docker compose logs studio-worker`. |
| `make demo` fails at sign-in | studio-core is not ready. | Run `make demo` again. It does not add items twice. |
| A lab step with a Groq model fails with 502 | The model or judge is a local Ollama model, and Ollama does not run. | Start with `make up-groq`. It sets the Groq model as default. |

## 5. Automatic check

`make e2e` runs every check below one time on a new test stack (compose project `evenbeam-e2e`), then removes the test stack. Stop your stack first (`make down`). The volumes of your stack do not change; the models are copied from its Ollama volume. Options are in `scripts/e2e.sh`, for example `E2E_KEEP=1` to keep the test stack after a failure. The GitHub workflow **E2E** runs the same script with the mock model; start it by hand.

The UI repository has a Playwright test of this script:

```bash
cd ../evenbeam-ui
E2E_BASE_URL=http://localhost:5173 E2E_PASSWORD=<admin password> npx playwright test e2e/demo.spec.ts
```

`e2e/acceptance.spec.ts` checks the other Stage 1 scenarios: the labs of the deployment and the Providers page, RAG as steps, the code reviewer gate, and speed and tokens. Run it after `demo.spec.ts`.

`e2e/stage2.spec.ts` checks steps 11 to 13, the old team addresses and the `evenbeam` CLI. Run it after `demo.spec.ts`. Set `E2E_PLATFORM_DIR` to this folder to also run the CLI in the studio-core container.

Add `E2E_REAL=1` to also check the verdicts (v1 FAIL, v2 PASS). With a
Groq model, also add `E2E_MODEL=groq-qwen3.8-27b`.
