---
name: atlas-metrics-shards
description: "MongoDB Atlas sharded-cluster health, read-only through the atlas CLI: balancer state, config server availability, the balancing window, data size and load per shard (CPU, reads, writes, read latency, range deletions), data skew between shards, and optional time series per shard. Use when the user asks \"is my sharded cluster balanced\", \"which shard is hot\", \"is the balancer running\", \"are the config servers up\", \"data skew across shards\", \"CPU per shard over the last day\". Never changes the cluster."
---

# Atlas metrics: shards

Atlas's sharding insights for one sharded cluster. Each shard's numbers average its member
nodes. A replica set has no shards: the command says so (exit 2) and points to `snapshot`.

## Run it

The engine is `../../scripts/atlas-metrics.sh`, resolved relative to the directory
of this `SKILL.md`. Call it `$AM` below.

```bash
$AM shards --cluster <name>                                   # state + load per shard, now
$AM shards --cluster <name> --measurement SYSTEM_CPU --last 24h
$AM shards --cluster <name> --measurement QUEUES --measurement DISK_LATENCY --node-type PRIMARIES
```

- `--measurement` (repeatable) adds a series per shard: `SYSTEM_CPU`, `SYSTEM_MEMORY`,
  `SYSTEM_NETWORK`, `DISK_IOPS`, `DISK_LATENCY`, `DISK_THROUGHPUT`, `DISK_SPACE`,
  `CONNECTIONS`, `OPCOUNTERS`, `QUEUES`, `REPLICATION_LAG`.
- The engine picks the granularity itself (PT1M up to PT3H): Atlas refuses more than 1000
  points per series. `--granularity` is refused; a window too long even at PT3H is refused.

## Read the result

- **Config servers unavailable is critical:** migrations and metadata changes stop.
- **Skew** compares the largest and smallest shard's data. A hot shard with normal data
  points at the shard key, not the data size.
- A **null point is a gap**, never zero load. New shards have none for their first minutes.
- A shard's own Atlas alerts raise the verdict (warning → warn, error/critical → crit).

Exit codes are as in `atlas-metrics-snapshot`. Report 2–5 as failures, never as "nothing found".

## Next steps

- One shard's nodes in detail → `atlas-metrics-snapshot --shard <replica set name>`.
- Which collections drive a hot shard → `atlas-metrics-collections --host <node>`.

Not yet seen on a live sharded cluster; built and tested against the Admin API's schema.
