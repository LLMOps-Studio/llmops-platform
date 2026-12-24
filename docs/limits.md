# Limits of Evenbeam v1

This page tells what Evenbeam v1 does not do, and what its numbers do not show. Read it before you use the platform for a decision.

## Product limits

| Limit | What it means |
|---|---|
| No single sign-on (SSO) | Users sign in with a username and a password (argon2id) or an API key. There is no OIDC, SAML or LDAP. An admin makes the users. |
| No live monitoring | The platform tests a version before a release and again each night. It does not watch the traffic of a version in production. You can import traces from Langfuse, OTel or JSONL files into a golden set, but the platform does not collect them. |
| Light upload checks | studio-core refuses archives, programs, pickles and PDF files with active content (see the studio-core README, "Upload checks"). It does not open files with a parser and does not scan for malware. A quarantine and a scanner without network access come after v1.0.0. |
| No prompt injection check | A dataset row, a corpus page or a trace can contain text that tells the model to do something else. The platform does not find such text. The model reads it as data in runs, gates and lab calls. Use corpora and golden sets from sources that you trust. |
| Remote models are not fully repeatable | For an Ollama model, a gate records the digest, so a changed model shows. A remote provider (for example Groq) gives no digest: the same model name can give other answers on another day. A gate records the provider and the upstream model name, but the platform cannot prove that the remote model did not change. |
| Fleet tested with the mock model | `make demo FLEET=100` runs 100 agents with gates through the normal API and the run queue, on the mock model. There is no test of 100 or 200 agents with real model inference on one machine. With a real model, the time of a nightly check grows with the number of production versions. |
| One machine | The compose stack runs on one host. There is no high-availability setup and no Kubernetes chart. |
| Two languages | The UI is in English and Turkish. The API messages are in English. |

## Two kinds of numbers

The benchmark numbers of the platform README are of two kinds. Do not mix them.

| Kind | What it measures | Example |
|---|---|---|
| Control plane | The time that the platform adds: the gateway key check, the rate limit, the queue, the HTTP hops, the run engine. It uses the mock model, so the model takes no time. | "Latency that the gateway adds: p50 3.0 ms" |
| Inference | The time and the result of a real model on a given machine. It depends on the model, the quantization, the hardware and the load. | "Gate duration of the chat suite with llama3.2:3b" |

A control-plane number does not tell how fast your model answers. An inference number is true only for the machine, the model and the date that it names.

## Statistical limits of a gate

- A gate needs at least 30 items for a rate and 20 for latency. With fewer items, the verdict is `NOT_ENOUGH_DATA`.
- The comparison with the baseline is a non-inferiority test with a margin. A `PASS` means "not worse than the margin", not "better".
- The verdict is only as good as the golden set. A small or one-sided golden set can pass a weak version.
