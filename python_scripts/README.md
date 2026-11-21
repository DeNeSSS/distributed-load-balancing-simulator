# Comprehensive Network Report

Run the report from the project virtual environment:

```sh
cd python_scripts
../.venv/bin/python main.py --dir ../measurements/<run-directory>
```

The generated report is written to `plots/` using the measurement-based name
`[mode]_[algorithm]_w[worker-count]_t[task-count]_[measurement-id].html`.

The report reads each request's `metadata.history` and includes:

- zoomable and scrollable time axes;
- a selectable request history timeline;
- worker utilization, overhead, response-time distribution, and node activity;
- delegation and execution events from the full request path.
- event filters for submit, receive, pass, queued, dequeued, started, and finished, each with its own color.