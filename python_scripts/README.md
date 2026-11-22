# Comprehensive Network Report

Run the report from the project virtual environment:

```sh
cd python_scripts
../.venv/bin/python main.py --dir ../measurements/<run-directory>
```

The generated report is written to `plots/` using the measurement-based name
`[mode]_[algorithm]_w[worker-count]_t[task-count]_[measurement-id].html`. When
the input directory is a run directory directly under the configured
measurement directory, that directory is renamed to the same name without the
`.html` extension after the report is generated. The measurement directory
defaults to `measurements/` and can be overridden with
`DISTLB_MEASUREMENT_DIR`. If the renamed directory already exists, the script
reports an error instead of merging or overwriting measurement data.

The report reads each request's `metadata.history` and includes:

- zoomable and scrollable time axes;
- a selectable request history timeline;
- worker utilization, overhead, response-time distribution, and node activity;
- delegation and execution events from the full request path.
- event filters for submit, receive, pass, queued, dequeued, started, and finished, each with its own color.