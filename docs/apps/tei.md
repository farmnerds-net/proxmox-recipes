# Text Embeddings Inference (TEI)

[Text Embeddings Inference](https://github.com/huggingface/text-embeddings-inference)
by Hugging Face turns text into vectors for search (embedding), and puts
search results in the right order (reranking).

## Install

Run this on the Proxmox VE host as root:

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/farmnerds-net/proxmox-recipes/main/ct/tei.sh)"
```

It asks no questions of its own. The recipe:

- compiles TEI in the container, because there are no Linux downloads: plan
  for a slow install, faster with more cores
- runs two services, because one TEI process serves one model:
  [`BAAI/bge-m3`](https://huggingface.co/BAAI/bge-m3) for embedding, in many
  languages, and
  [`BAAI/bge-reranker-base`](https://huggingface.co/BAAI/bge-reranker-base)
  for reranking, in English and Chinese
- downloads both models (about 3.5 GB) and creates an API key

## Defaults

| Setting | Value                             |
| ------- | --------------------------------- |
| OS      | Debian 13, unprivileged container |
| CPU     | 8 cores                           |
| Memory  | 12288 MB                          |
| Disk    | 32 GB                             |
| Network | DHCP on `vmbr0`                   |

There is no GPU support: both models run on the CPU.

### Other models

Set one or both before the command:

```bash
export TEI_EMBED_MODEL=intfloat/multilingual-e5-large
export TEI_RERANK_MODEL=BAAI/bge-reranker-v2-m3
```

Pick models that have an `onnx` folder on Hugging Face: others work, but much
slower. `bge-reranker-v2-m3` above knows many more languages but has none: on
8 cores it took 45 seconds to rank 20 passages of 300 words, and the default
took 3.

## After install

Show the API key, inside the container (`pct enter <id>`):

```bash
grep API_KEY /etc/tei/tei.env
```

```bash
# Embedding (there is an OpenAI-style /v1/embeddings too)
curl http://<container-ip>:8080/embed \
  -H "Authorization: Bearer <key>" -H "Content-Type: application/json" \
  -d '{"inputs": "What is a goat?"}'

# Reranking
curl http://<container-ip>:8081/rerank \
  -H "Authorization: Bearer <key>" -H "Content-Type: application/json" \
  -d '{"query": "What is a goat?", "texts": ["Paris is in France", "Goats are farm animals"]}'
```

Each service has API docs at `/docs`. There is no HTTPS: keep it on a trusted
network.

### Long texts

Embedding reads the first 2048 tokens of a text, about 1500 words, and
reranking the first 512 tokens of the question and a passage together. The
rest is **ignored without an error**, so split documents into smaller pieces
first, which search needs anyway. For embedding, `MAX_BATCH_TOKENS` raises the
limit, up to 8192 with `bge-m3`, but memory use grows much faster than the
number: the full 8192 did not fit in 12 GB.

### Moving the container

TEI is compiled for this machine's CPU. If the container moves to a host with
a much older CPU, TEI may stop with "illegal instruction".

## Ports and config

| Port | What |
| ---- | ---- |
| 8080/tcp | Embedding |
| 8081/tcp | Reranking |

The key is in `/etc/tei/tei.env`; the models are in `/etc/tei/embed.env` and
`/etc/tei/rerank.env`. After a change: `systemctl restart 'tei@*'`. If you
change the embedding model, embed everything you stored again: vectors from
different models can't be compared.

## Updating

`recipe update` compiles the newest release while the old one keeps running,
then switches. If the new one does not start, the old one comes back.

## Upstream docs

- [Local install](https://github.com/huggingface/text-embeddings-inference#local-install)
- [Supported models](https://huggingface.co/docs/text-embeddings-inference/supported_models)
- [Options](https://huggingface.co/docs/text-embeddings-inference/cli_arguments)
