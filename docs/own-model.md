# Add your own model to Ollama

Use this procedure to test a fine-tuned model with the release gate. The model must be a GGUF file, e.g. the export of a fine-tune with llama.cpp or Unsloth.

## 1. Make a Modelfile

Put the Modelfile and the GGUF file in one folder:

```
FROM ./my-model.Q4_K_M.gguf
PARAMETER temperature 0
TEMPLATE """{{ if .System }}<|system|>{{ .System }}<|end|>{{ end }}<|user|>{{ .Prompt }}<|end|><|assistant|>"""
```

Use the chat template of the base model. If the template is wrong, the model answers badly and the gate fails.

## 2. Create the model in the Ollama of the stack

The stack must run with the `ollama` profile.

```bash
docker cp ./my-model evenbeam_ollama:/tmp/my-model
docker exec evenbeam_ollama sh -c "cd /tmp/my-model && ollama create my-model -f Modelfile"
docker exec evenbeam_ollama ollama list
```

## 3. Use the model

The gateway sends a model name without an alias to Ollama (`default_provider: ollama` in `gateway/gateway.yaml`). Thus `my-model` is available without a change to the configuration:

1. Open an agent. Create a version with the model `my-model`.
2. Run the gate.
3. Compare the gate with the gate of the base model (**Compare versions**).

The gate report shows the digest of the model weights under **Resolved inputs**. If you run `ollama create` again with new weights, the digest changes. A new gate then does not use an earlier result.

## 4. Give the model a short name (optional)

A model of a provider gets its name in the app: **Operate > Providers > Models of the providers**. No restart is necessary.

For an Ollama model, add an alias to `gateway/gateway.yaml`, then restart the gateway (`make up-groq` or `make up`):

```yaml
models:
  support-ft: {provider: ollama, model: my-model}
```

## Memory

A 3B model in Q4 needs approximately 2.5 GB of memory; a 7B model approximately 5 GB. See the memory table in the [README](../README.md#architecture).
