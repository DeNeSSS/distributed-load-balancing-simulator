import argparse
import html
import io
import json
import re
import tempfile
from pathlib import Path

import pandas as pd
import plotly.graph_objects as go

from data_loader import load_network_data, parse_time


METRICS = (
    ("response_time", "Válaszidő", "ResponseTime_ms", "ms"),
    ("hop_count", "Hop count", "HopCount", "hop"),
    ("overhead", "Overhead", "Overhead_ms", "ms"),
    ("utilization", "Átlagos worker-kihasználtság", "Utilization_pct", "%"),
)
_CACHE_FILENAME = ".distlb_measurement_cache"
_CACHE_VERSION = 1
_DATAFRAME_KEYS = (
    "timeline",
    "overhead",
    "hops",
    "topology",
    "worker_utilization",
    "worker_intervals",
    "task_history",
)


def _measurement_label(path, root):
    path = Path(path)
    root = Path(root)
    relative_path = path.relative_to(root) if path.is_relative_to(root) else path
    parts = [
        re.sub(r"_\d{8}T\d{6}Z$", "", part)
        for part in relative_path.parts
        if not re.fullmatch(r"repeat-\d+", part, flags=re.IGNORECASE)
    ]
    return "_".join(parts) or path.name


def _read_measurement_cache(cache_path):
    try:
        cache = json.loads(cache_path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise ValueError(
            f"Cannot read measurement cache {cache_path}; delete it to reload the source data"
        ) from error

    if not isinstance(cache, dict) or cache.get("version") != _CACHE_VERSION:
        raise ValueError(
            f"Unsupported measurement cache {cache_path}; delete it to reload the source data"
        )

    payload = cache.get("data")
    if (
        not isinstance(payload, dict)
        or not isinstance(payload.get("frames"), dict)
        or not isinstance(payload.get("dtypes"), dict)
    ):
        raise ValueError(
            f"Invalid measurement cache {cache_path}; delete it to reload the source data"
        )
    try:
        data = {}
        for key in _DATAFRAME_KEYS:
            frame = pd.read_json(io.StringIO(payload["frames"][key]), orient="table")
            dtypes = payload["dtypes"][key]
            frame = frame.astype(dtypes)
            for column, dtype in dtypes.items():
                if dtype == "object":
                    frame[column] = frame[column].where(frame[column].notna(), None)
            data[key] = frame
        data["sim_info"] = payload["sim_info"]
        data["first_received"] = parse_time(payload["first_received"])
        data["observation_ms"] = payload["observation_ms"]
    except (KeyError, TypeError, ValueError) as error:
        raise ValueError(
            f"Invalid measurement cache {cache_path}; delete it to reload the source data"
        ) from error
    return data


def _write_measurement_cache(cache_path, data):
    payload = {
        "version": _CACHE_VERSION,
        "data": {
            "frames": {
                key: data[key].to_json(orient="table", date_format="iso")
                for key in _DATAFRAME_KEYS
            },
            "dtypes": {
                key: {column: str(dtype) for column, dtype in data[key].dtypes.items()}
                for key in _DATAFRAME_KEYS
            },
            "sim_info": data["sim_info"],
            "first_received": (
                data["first_received"].isoformat()
                if data["first_received"] is not None
                else None
            ),
            "observation_ms": data["observation_ms"],
        },
    }
    temporary_path = None
    try:
        with tempfile.NamedTemporaryFile(
            mode="w",
            encoding="utf-8",
            dir=cache_path.parent,
            prefix=f"{cache_path.name}.",
            suffix=".tmp",
            delete=False,
        ) as cache_file:
            temporary_path = Path(cache_file.name)
            json.dump(payload, cache_file, ensure_ascii=False, allow_nan=False)
        temporary_path.replace(cache_path)
    finally:
        if temporary_path is not None and temporary_path.exists():
            temporary_path.unlink()


def load_measurement_data(directory):
    measurement_dir = Path(directory).expanduser().resolve()
    cache_path = measurement_dir / _CACHE_FILENAME
    if cache_path.exists():
        return _read_measurement_cache(cache_path)

    data = load_network_data(measurement_dir)
    _write_measurement_cache(cache_path, data)
    return data


def discover_measurements(directory):
    root = Path(directory).expanduser().resolve()
    if not root.is_dir():
        raise FileNotFoundError(f"Measurement directory does not exist: {root}")

    measurement_dirs = set()
    generator_files = list(root.rglob("*_g.json"))
    generator_files.extend(
        path for path in root.rglob("generator*.json")
        if path not in generator_files
    )
    if generator_files:
        measurement_dirs.update(path.parent for path in generator_files)
    else:
        for path in sorted(root.rglob("*.json")):
            try:
                data = json.loads(path.read_text(encoding="utf-8"))
            except json.JSONDecodeError as error:
                raise ValueError(f"Invalid JSON measurement file {path}: {error}") from error
            if data.get("component") == "Generator":
                measurement_dirs.add(path.parent)

    if not measurement_dirs:
        raise ValueError(f"No generator measurement files found under {root}")
    return sorted(measurement_dirs, key=lambda path: str(path))


def _binned_means(frame, value_column):
    if frame.empty or value_column not in frame or "Elapsed_s" not in frame:
        return None, None
    valid = frame.dropna(subset=["Elapsed_s", value_column]).copy()
    if valid.empty:
        return None, None
    valid["Second"] = valid["Elapsed_s"].clip(lower=0).astype(float).floordiv(1)
    grouped = valid.groupby("Second", as_index=False)[value_column].mean()
    return grouped["Second"] + 0.5, grouped[value_column]


def _utilization_series(data):
    intervals = data["worker_intervals"]
    if intervals.empty or data["first_received"] is None:
        return None, None

    final_second = max(
        0.0,
        float(intervals["Elapsed_end_s"].max()),
        float(data["observation_ms"] / 1000),
    )
    bucket_count = max(1, int(final_second) + (1 if final_second % 1 else 0))
    capacity = max(1, int(data["sim_info"]["total_capacity"]))
    x_values, utilization_values = [], []

    for second in range(bucket_count):
        bucket_start, bucket_end = float(second), float(second + 1)
        busy_ms = 0.0
        for interval in intervals.itertuples():
            overlap = max(
                0.0,
                min(bucket_end, max(0.0, interval.Elapsed_end_s))
                - max(bucket_start, interval.Elapsed_start_s),
            )
            busy_ms += overlap * 1000
        observed_seconds = min(1.0, max(0.0, final_second - bucket_start))
        if observed_seconds == 0 and final_second == 0:
            observed_seconds = 1.0
        x_values.append(second + observed_seconds / 2)
        utilization_values.append(min(
            100.0,
            busy_ms / (observed_seconds * 1000 * capacity) * 100
            if observed_seconds > 0 else 0.0,
        ))
    return x_values, utilization_values


def _incomplete_request_count(data):
    return int(data["sim_info"].get(
        "incomplete_requests",
        max(
            0,
            int(data["sim_info"].get("generated_requests", 0))
            - int(data["sim_info"].get("completed_requests", 0)),
        ),
    ))


def _worker_distribution_deviations(data, event):
    worker_utilization = data["worker_utilization"]
    task_history = data["task_history"]
    if (
        worker_utilization.empty
        or task_history.empty
        or not {"Node", "Capacity"}.issubset(worker_utilization.columns)
        or not {"Event", "Node", "Request", "Sequence"}.issubset(task_history.columns)
    ):
        return None, None

    capacities = {
        str(row.Node): max(1.0, float(row.Capacity))
        for row in worker_utilization[["Node", "Capacity"]].itertuples(index=False)
    }
    worker_events = task_history[
        task_history["Event"].eq(event)
        & task_history["Node"].astype(str).isin(capacities)
    ].sort_values(["Request", "Sequence"], kind="stable")
    unique_worker_events = worker_events.drop_duplicates("Request", keep="first")
    if unique_worker_events.empty:
        return None, None

    event_counts = unique_worker_events["Node"].astype(str).value_counts()
    normalized_counts = [
        float(event_counts.get(node, 0)) / capacity
        for node, capacity in capacities.items()
    ]
    mean_count = sum(normalized_counts) / len(normalized_counts)
    if mean_count <= 0:
        return None, None

    deviations = [abs(count - mean_count) for count in normalized_counts]
    return (
        max(deviations) / mean_count * 100,
        sum(deviations) / len(deviations) / mean_count * 100,
    )


def _worker_distribution_figure(measurements, metric_index, title):
    labels = [label for label, _ in measurements]
    figure = go.Figure()
    for event, name, color in (
        ("receive", "Kezdeti kiosztás (első worker-fogadás)", "#2563eb"),
        ("started", "Tényleges végrehajtás", "#f59e0b"),
    ):
        values = [
            _worker_distribution_deviations(data, event)[metric_index]
            for _, data in measurements
        ]
        figure.add_trace(go.Bar(
            x=labels,
            y=values,
            name=name,
            marker_color=color,
            text=[f"{value:.1f}%" if value is not None else "" for value in values],
            textposition="outside",
            hovertemplate="%{x}<br>" + name + ": %{y:.1f}%<extra></extra>",
        ))
    figure.update_layout(
        title=title,
        xaxis_title="Mérés",
        yaxis_title="Relatív eltérés az átlagtól (%)",
        yaxis=dict(rangemode="tozero", ticksuffix="%"),
        barmode="group",
        bargap=0.35,
        plot_bgcolor="white",
        height=520,
        margin=dict(t=110, b=165),
        legend=dict(orientation="h", y=1.08, x=0, yanchor="bottom"),
    )
    figure.update_xaxes(showgrid=True, gridcolor="#e2e8f0")
    for index, label in enumerate(labels):
        if all(trace.y[index] is None for trace in figure.data):
            figure.add_annotation(
                x=label,
                y=0,
                text="n/a",
                showarrow=False,
                yshift=14,
                font=dict(color="#64748b"),
            )
    return figure


def create_comparison_figures(measurements, selected_metrics):
    figures = {}
    metric_data = {
        "response_time": lambda data: _binned_means(data["hops"], "ResponseTime_ms"),
        "hop_count": lambda data: _binned_means(data["hops"], "HopCount"),
        "overhead": lambda data: _binned_means(data["overhead"], "Overhead_ms"),
        "utilization": _utilization_series,
    }

    for key, title, _value, unit in METRICS:
        if key not in selected_metrics:
            continue
        figure = go.Figure()
        for label, data in measurements:
            x_values, y_values = metric_data[key](data)
            if x_values is None or y_values is None:
                continue
            figure.add_trace(go.Scatter(
                x=x_values,
                y=y_values,
                mode="lines+markers",
                name=label,
                connectgaps=False,
            ))
        if not figure.data:
            continue
        figure.update_layout(
            title=title,
            xaxis_title="Eltelt idő az első received eseménytől (s)",
            yaxis_title=unit,
            hovermode="x unified",
            plot_bgcolor="white",
            height=390,
            margin=dict(t=65, b=115),
            legend=dict(orientation="h", y=-0.3, x=0, yanchor="top"),
        )
        figure.update_xaxes(showgrid=True, gridcolor="#e2e8f0", rangeslider_visible=False)
        figures[key] = figure

    error_figure = go.Figure()
    labels = []
    incomplete_counts = []
    for label, data in measurements:
        labels.append(label)
        incomplete_counts.append(_incomplete_request_count(data))
    error_figure.add_trace(go.Bar(
        x=labels,
        y=incomplete_counts,
        name="Befejezetlen kérések",
        marker_color="#f59e0b",
        text=incomplete_counts,
        textposition="outside",
        hovertemplate="%{x}<br>Befejezetlen: %{y}<extra></extra>",
    ))
    if error_figure.data:
        error_figure.update_layout(
            title="Befejezetlen kérések",
            xaxis_title="Mérés",
            yaxis_title="Kérelemszám",
            yaxis=dict(rangemode="tozero", dtick=1),
            bargap=0.35,
            plot_bgcolor="white",
            height=390,
            margin=dict(t=65, b=115),
            legend=dict(orientation="h", y=-0.3, x=0, yanchor="top"),
        )
        error_figure.update_xaxes(
            showgrid=True, gridcolor="#e2e8f0", rangeslider_visible=False
        )
        figures["errors"] = error_figure

    figures["initial_distribution_max_deviation"] = _worker_distribution_figure(
        measurements,
        0,
        "Kérés eloszlás · legnagyobb relatív eltérés",
    )
    figures["initial_distribution_mean_deviation"] = _worker_distribution_figure(
        measurements,
        1,
        "Kérés eloszlás · átlagos relatív eltérés",
    )
    return figures


def write_comparison_report(measurements, selected_metrics, filename):
    figures = create_comparison_figures(measurements, selected_metrics)
    if not figures:
        raise ValueError("No selected metric has data in the chosen measurements")

    output = Path(filename).expanduser().resolve()
    output.parent.mkdir(parents=True, exist_ok=True)
    with output.open("w", encoding="utf-8") as report:
        report.write(
            "<!doctype html><html lang='hu'><head><meta charset='utf-8'>"
            "<meta name='viewport' content='width=device-width, initial-scale=1'>"
            "<title>Mérések összehasonlítása</title><style>"
            "body{margin:0;background:#f1f5f9;color:#1e293b;font-family:system-ui,sans-serif}"
            "main{max-width:1500px;margin:auto;padding:28px}"
            ".card{background:white;border-radius:14px;padding:22px;margin-bottom:20px;"
            "box-shadow:0 4px 18px rgba(15,23,42,.06)}"
            "h1{margin-top:0}.muted{color:#64748b}li{margin:5px 0}"
            "@media(max-width:700px){main{padding:14px}}</style></head><body><main>"
            "<h1>Mérések összehasonlítása</h1>"
            "<section class='card'><h2>Kiválasztott mérések</h2><ul>"
        )
        for label, data in measurements:
            info = data["sim_info"]
            report.write(
                f"<li>{html.escape(label)} — {html.escape(info['algorithm'])}, "
                f"{info.get('generated_requests', info['total_requests'])} generált kérés, "
                f"{info['completed_requests'] if 'completed_requests' in info else info['total_requests']} befejezett, "
                f"{_incomplete_request_count(data)} befejezetlen, "
                f"{len(info['workers'])} worker</li>"
            )
        report.write("</ul><p class='muted'>Az időtengely minden mérésnél az első received "
                     "eseménytől indul. A pontok másodpercenkénti átlagot mutatnak. A "
                     "kéréseloszlási ábrák bal oldali oszlopa minden kérést az útvonalában "
                     "elsőként fogadó workerhez, jobb oldali oszlopa pedig a tényleges "
                     "végrehajtást elindító workerhez rendel. Egy kérés mindkét eloszlásban "
                     "legfeljebb egyszer szerepel, ezért a továbbítás nem számítódik többször. "
                     "A workerenkénti darabszámokat max_load kapacitással normalizáljuk; az "
                     "eltérést az így kapott átlaghoz viszonyított százalékban mutatjuk. "
                     "A kisebb érték egyenletesebb, kapacitáshoz arányosabb eloszlást jelez. "
                     "Nem számítható mérésnél az "
                     "érték n/a.</p></section>")
        first = True
        for figure in figures.values():
            report.write("<section class='card'>")
            report.write(figure.to_html(
                full_html=False,
                include_plotlyjs="cdn" if first else False,
                config={"responsive": True, "displaylogo": False},
            ))
            report.write("</section>")
            first = False
        report.write("</main></body></html>")
    return output


def _select_indices(prompt, items, allow_all=False, allow_ranges=False):
    raw = input(prompt).strip()
    if allow_all and raw.lower() in {"", "a", "all"}:
        return list(range(len(items)))
    return _parse_selection(raw, len(items), allow_ranges=allow_ranges)


def main():
    default_dir = Path(__file__).resolve().parent.parent / "measurements"
    parser = argparse.ArgumentParser(description="Compare multiple measurement runs over time.")
    parser.add_argument("--dir", default=default_dir, help="Measurement root directory")
    parser.add_argument(
        "--runs",
        help="Measurement numbers/ranges, e.g. '1,3-5' (or 'all')",
    )
    parser.add_argument("--metrics", help="Comma-separated metric names or numbers")
    parser.add_argument(
        "-o", "--output",
        default=Path(__file__).resolve().parent.parent / "plots" / "comparison_report.html",
        help="Output HTML file",
    )
    args = parser.parse_args()

    candidates = discover_measurements(args.dir)
    root = Path(args.dir).expanduser().resolve()
    labels = [_measurement_label(path, root) for path in candidates]

    print("1) Válaszd ki az összehasonlítandó méréseket:")
    for index, label in enumerate(labels, start=1):
        print(f"  {index}. {label}")
    if args.runs is None:
        run_indices = _select_indices(
            "Mérések sorszáma (pl. 1,3-5; az összeshez: a): ",
            candidates,
            allow_all=True,
            allow_ranges=True,
        )
    elif args.runs.strip().lower() == "all":
        run_indices = list(range(len(candidates)))
    else:
        run_indices = _select_indices_from_argument(args.runs, candidates)

    print("\n2) Válaszd ki a kiválasztott mérések összehasonlítandó mutatóit:")
    for index, (key, title, _column, unit) in enumerate(METRICS, start=1):
        print(f"  {index}. {title} ({unit}) [{key}]")
    if args.metrics is None:
        metric_indices = _select_indices(
            "Mutatók sorszáma (pl. 1,2,4; az összeshez: a): ",
            METRICS,
            allow_all=True,
        )
    elif args.metrics.strip().lower() == "all":
        metric_indices = list(range(len(METRICS)))
    else:
        metric_indices = _select_metrics_from_argument(args.metrics)
    chosen_metrics = [METRICS[index][0] for index in metric_indices]

    selected = []
    for index in run_indices:
        path = candidates[index]
        display_label = labels[index]
        print(f"Betöltés/cache használata: {display_label}")
        selected.append((display_label, load_measurement_data(path)))

    output = write_comparison_report(selected, chosen_metrics, args.output)
    print(f"Elkészült az összehasonlító report: {output}")


def _select_indices_from_argument(value, items):
    return _parse_selection(value, len(items), allow_ranges=True)


def _select_metrics_from_argument(value):
    names = {metric[0]: index for index, metric in enumerate(METRICS)}
    selection = []
    for item in value.split(","):
        item = item.strip().lower()
        if item in names:
            index = names[item]
        else:
            index = int(item) - 1
            if index < 0 or index >= len(METRICS):
                raise ValueError(f"Unknown metric selection: {item}")
        if index not in selection:
            selection.append(index)
    if not selection:
        raise ValueError("Select at least one metric")
    return selection


def _parse_selection(value, count, allow_ranges=False):
    selection = []
    for item in value.split(","):
        item = item.strip()
        if not item:
            continue
        if allow_ranges and "-" in item:
            parts = item.split("-")
            if len(parts) != 2 or not all(part.strip().isdigit() for part in parts):
                raise ValueError(f"Invalid selection: {item}")
            start, end = (int(part.strip()) for part in parts)
            if start > end:
                raise ValueError(f"Selection range must be ascending: {item}")
            values = range(start, end + 1)
        else:
            if not item.isdigit():
                raise ValueError(f"Invalid selection: {item}")
            values = (int(item),)

        for value in values:
            index = value - 1
            if index < 0 or index >= count:
                raise ValueError(f"Selection is outside the available range: {value}")
            if index not in selection:
                selection.append(index)
    if not selection:
        raise ValueError("Select at least one measurement")
    return selection


if __name__ == "__main__":
    main()
