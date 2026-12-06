# Measurement reports

Install the plotting dependencies from the repository root:

```sh
python3 -m pip install -r python_scripts/requirements.txt
```

## Incrementing generator hop counts

To increase every `hop_count` in all `*_g.json` files under `measurements/` by
one, run this from the repository root:

```sh
python3 python_scripts/increment_hop_count.py
```

An alternate measurement directory can be passed with `--dir`.

## Single-measurement dashboard

Pass a measurement directory or a parent directory containing nested
`repeat-*` runs. The JSON files are read recursively:

```sh
python3 python_scripts/main.py \
  --dir measurements/<date>/<mode>/<algorithm>/<profile>/repeat-01 \
  -o plots/measurement.html
```

The HTML dashboard is saved under `plots/`. It includes a measurement summary,
worker utilization, counts of received/passed/executed requests per worker,
overhead, hop count and response time over elapsed time, response-time
distribution, cumulative failures over elapsed time, worker-only event activity,
and request histories. The hop-count/response-time and failure axes start at
the earliest `received` event.

## Comparing measurements

The comparison report first lists measurement runs found below the measurement
root. Select runs by their displayed numbers (ranges such as `1-5` and
combinations such as `1-3,5` are supported), then select which time-series to
include: response time, hop count, overhead, and average worker utilization.
All selections are collected before any run data is loaded. The output also
always includes a cumulative failure chart. Each selected run is overlaid on
the same elapsed-time axes, anchored at that run's first `received` event.

```sh
python3 python_scripts/comparison_report.py
```

Selections can also be supplied as options:

```sh
python3 python_scripts/comparison_report.py \
  --dir measurements \
  --runs 1-3,5 \
  --metrics response_time,hop_count,overhead,utilization \
  --output plots/comparison.html
```

The comparison report always includes two additional grouped bar charts for
the selected runs: the maximum and mean relative deviation from the
capacity-normalized worker average. Each measurement has a pair of bars: the
left shows the first worker to receive each request, and the right shows the
worker where execution actually started. Each request is counted at most once
per distribution, so later forwarding or duplicate start events do not inflate
the totals. Per-worker counts are divided by `max_load`, including workers with
zero events. The charts show each deviation from the mean normalized count as
a percentage; lower values indicate a more even, capacity-proportional
distribution. Deviations are divided by the mean normalized count, so the
charts are comparable across runs with different request volumes. The
maximum-deviation chart shows the largest relative worker deviation; the
mean-deviation chart averages relative deviations across all workers.

The comparison tool treats each directory containing a generator record as one
measurement, so runs such as `repeat-01` and `repeat-02` remain individually
selectable. The processed data is cached in a hidden
`.distlb_measurement_cache` file in each selected measurement directory. An
existing cache is reused until it is manually deleted; remove that file to
reload changed source JSON files. The source measurement JSON files are not
modified.
