import json
import re
from collections import Counter, defaultdict
from pathlib import Path

import pandas as pd


EVENT_TYPES = {
    "submitted": "submit",
    "submit": "submit",
    "received": "receive",
    "receive": "receive",
    "passed": "pass",
    "pass": "pass",
    "delegated": "pass",
    "queued": "queued",
    "dequeued": "dequeued",
    "executed": "started",
    "executing": "started",
    "started": "started",
    "finished": "finished",
}


def parse_time(value):
    if not value:
        return None
    return pd.to_datetime(value, utc=True)


def normalize_event(event):
    return EVENT_TYPES.get(str(event).lower(), str(event).lower())


def _node_name(node):
    return str(node or "").split("@", maxsplit=1)[0]


def _node_role(node, component="", state=None):
    name = _node_name(node).lower()
    component = str(component).lower()
    if "generator" in component or name.endswith("_g"):
        return "generator"
    if "load_balancer" in name or name.endswith("_lb"):
        return "load_balancer"
    if "worker" in name or re.search(r"_\d+$", name):
        return "worker"

    spec = (state or {}).get("server_spec", {})
    load_balancer = str(spec.get("load_balancer", "")).lower()
    if load_balancer.endswith("noloadbalance"):
        return "worker"
    if load_balancer:
        return "load_balancer"
    return "unknown"


def _safe_algorithm(value):
    return str(value or "Ismeretlen").split(".")[-1]


def _path_metadata(directory):
    parts = list(directory.parts)
    mode = None
    algorithm = None
    for part in parts:
        match = re.match(
            r"(?P<algorithm>.+)_(?P<mode>classic|dist|distributed)_\d{8}t",
            part,
            flags=re.IGNORECASE,
        )
        if match:
            algorithm = match.group("algorithm")
            mode = (
                "distributed"
                if match.group("mode").lower() == "dist"
                else match.group("mode").lower()
            )

    for index, part in enumerate(parts[:-1]):
        if part.lower() in {"classic", "distributed", "dist"}:
            mode = "distributed" if part.lower() == "dist" else part.lower()
            candidate = parts[index + 1]
            if not candidate.lower().startswith("repeat-") and not re.match(
                r"^(?:20)?\d{6}t", candidate, flags=re.IGNORECASE
            ):
                algorithm = algorithm or candidate

    return mode, algorithm


def load_network_data(directory="."):
    root = Path(directory).expanduser().resolve()
    if not root.is_dir():
        raise FileNotFoundError(f"Measurement directory does not exist: {root}")

    paths = sorted(root.rglob("*.json"))
    if not paths:
        raise ValueError(f"No JSON measurement files found under {root}")

    records = []
    for path in paths:
        try:
            data = json.loads(path.read_text(encoding="utf-8"))
        except json.JSONDecodeError as error:
            raise ValueError(f"Invalid JSON measurement file {path}: {error}") from error
        if not isinstance(data, dict) or not isinstance(data.get("state"), dict):
            raise ValueError(f"Measurement file must contain an object state: {path}")

        node = _node_name(data.get("node") or path.stem)
        state = data["state"]
        records.append({
            "path": path,
            "component": data.get("component", ""),
            "node": node,
            "role": _node_role(node, data.get("component", ""), state),
            "state": state,
        })

    worker_nodes = {
        record["node"] for record in records if record["role"] == "worker"
    }
    worker_metrics = {}
    worker_history_counts = defaultdict(Counter)
    worker_intervals = []
    timeline_events = []
    task_history = []
    edges = []
    request_metrics = {}
    history_execution = {}
    path_mode, path_algorithm = _path_metadata(root)
    sim_info = {
        "workers": [],
        "load_balancer": "Nincs / Elosztott",
        "mode": path_mode or "distributed",
        "algorithm": path_algorithm or "Ismeretlen",
        "task_type": "Ismeretlen",
        "total_requests": 0,
        "generated_requests": 0,
        "completed_requests": 0,
        "incomplete_requests": 0,
        "successful_requests": 0,
        "failed_requests": 0,
        "avg_hop_count": 0.0,
        "avg_response_time_ms": 0.0,
        "total_capacity": 0,
    }

    for record in records:
        state = record["state"]
        node = record["node"]
        role = record["role"]
        spec = state.get("server_spec", {})

        if role == "load_balancer":
            sim_info["load_balancer"] = "Dedikált"
            sim_info["algorithm"] = _safe_algorithm(spec.get("load_balancer"))
            sim_info["mode"] = str(spec.get("load_balancer_mode", sim_info["mode"]))
            sim_info["task_type"] = _safe_algorithm(spec.get("task", sim_info["task_type"]))
        elif role == "worker":
            worker_nodes.add(node)
            if sim_info["task_type"] == "Ismeretlen":
                sim_info["task_type"] = _safe_algorithm(spec.get("task"))

            capacity = max(1, int(spec.get("max_load", 1)))
            sim_info["total_capacity"] += capacity
            metrics = worker_metrics.setdefault(node, {
                "Node": node,
                "Busy_ms": 0.0,
                "Requests": 0,
                "Received": 0,
                "Passed": 0,
                "Executed": 0,
                "Capacity": capacity,
            })
            metrics["Capacity"] = capacity

            stats = state.get("statistics_data", {})
            execution_starts = {}
            execution_ends = {}
            for item in stats.get("work_log", []):
                if not isinstance(item, list) or len(item) < 3:
                    continue
                event, timestamp, request_id = item[:3]
                if event not in {"executed", "finished"}:
                    continue

                event_time = parse_time(timestamp)
                if event_time is None:
                    continue
                request_id = str(request_id)
                target = execution_starts if event == "executed" else execution_ends
                target.setdefault(request_id, event_time)

            for request_id, start_time in execution_starts.items():
                end_time = execution_ends.get(request_id)
                if end_time is None or end_time < start_time:
                    continue

                duration_ms = (end_time - start_time).total_seconds() * 1000
                metrics["Busy_ms"] += duration_ms
                metrics["Requests"] += 1
                worker_intervals.append({
                    "Node": node,
                    "Request": request_id,
                    "Start": start_time,
                    "End": end_time,
                    "Busy_ms": duration_ms,
                })
                if request_id:
                    history_execution[request_id] = {
                        "node": node,
                        "exec_time": start_time,
                        "fin_time": end_time,
                    }

            if not execution_starts:
                for item in stats.get("executed_requests", []):
                    if not isinstance(item, list) or len(item) < 3:
                        continue
                    start, end, request = item[:3]
                    start_time, end_time = parse_time(start), parse_time(end)
                    if (
                        start_time is None
                        or end_time is None
                        or end_time < start_time
                        or not isinstance(request, dict)
                    ):
                        continue

                    request_id = str(request.get("id", ""))
                    duration_ms = (end_time - start_time).total_seconds() * 1000
                    metrics["Busy_ms"] += duration_ms
                    metrics["Requests"] += 1
                    worker_intervals.append({
                        "Node": node,
                        "Request": request_id,
                        "Start": start_time,
                        "End": end_time,
                        "Busy_ms": duration_ms,
                    })
                    if request_id:
                        history_execution[request_id] = {
                            "node": node,
                            "exec_time": start_time,
                            "fin_time": end_time,
                        }

        if role == "generator":
            generator_requests = state.get("requests", {})
            sim_info["generated_requests"] = len(generator_requests)
            incomplete_requests = 0
            for request in generator_requests.values():
                metadata = request.get("metadata", {})
                start_time = parse_time(metadata.get("start_time"))
                end_time = parse_time(metadata.get("end_time"))
                if start_time is None or end_time is None or end_time < start_time:
                    incomplete_requests += 1
            sim_info["incomplete_requests"] = incomplete_requests

            for request_id, request in state.get("requests", {}).items():
                metadata = request.get("metadata", {})
                history = metadata.get("history", [])
                for sequence, entry in enumerate(history, start=1):
                    event_time = parse_time(entry.get("timestamp"))
                    if event_time is None:
                        continue
                    history_node = _node_name(entry.get("node"))
                    target = _node_name(entry.get("target"))
                    event = normalize_event(entry.get("event", "unknown"))
                    for candidate in (history_node, target):
                        if candidate and _node_role(candidate) == "worker":
                            worker_nodes.add(candidate)
                    if _node_role(history_node) == "worker":
                        worker_history_counts[history_node][event] += 1

                    timeline_events.append({
                        "Time": event_time,
                        "Node": history_node,
                        "Change": 1 if event == "started" else -1 if event == "finished" else 0,
                        "QueueCount": entry.get("queue_length"),
                        "Request": str(request_id),
                        "Event": event,
                        "CurrentLoad": entry.get("current_load"),
                    })
                    task_history.append({
                        "Request": str(request_id),
                        "Sequence": sequence,
                        "Time": event_time,
                        "Event": event,
                        "Node": history_node,
                        "Target": target,
                        "CurrentLoad": entry.get("current_load"),
                        "QueueLength": entry.get("queue_length"),
                    })
                    if event == "pass" and history_node and target:
                        edges.append({"source": history_node, "target": target})

                    if _node_role(history_node) == "worker":
                        if event == "started":
                            history_execution[str(request_id)] = {
                                "node": history_node,
                                "exec_time": event_time,
                            }
                        elif (
                            event == "finished"
                            and history_execution.get(str(request_id), {}).get("node") == history_node
                        ):
                            history_execution[str(request_id)]["fin_time"] = event_time

                start_time = parse_time(metadata.get("start_time"))
                end_time = parse_time(metadata.get("end_time"))
                first_receive = min(
                    (
                        parse_time(entry.get("timestamp"))
                        for entry in history
                        if normalize_event(entry.get("event", "")) == "receive"
                        and parse_time(entry.get("timestamp")) is not None
                    ),
                    default=None,
                )
                if start_time is not None:
                    timeline_events.append({
                        "Time": start_time,
                        "Node": "generator",
                        "Change": 0,
                        "QueueCount": None,
                        "Request": str(request_id),
                        "Event": "submit",
                        "CurrentLoad": None,
                    })

                if start_time is None or end_time is None or end_time < start_time:
                    continue

                response_ms = (end_time - start_time).total_seconds() * 1000
                result = metadata.get("result", "ok")
                request_metrics[str(request_id)] = {
                    "Request": str(request_id),
                    "Time": end_time,
                    "Start": start_time,
                    "FirstReceived": first_receive,
                    "HopCount": int(metadata.get("hop_count", 0) or 0),
                    "ResponseTime_ms": response_ms,
                    "Result": result,
                    "history": history,
                }
                timeline_events.append({
                    "Time": end_time,
                    "Node": "generator",
                    "Change": 0,
                    "QueueCount": None,
                    "Request": str(request_id),
                    "Event": "finished",
                    "CurrentLoad": None,
                })

    sim_info["workers"] = sorted(worker_nodes)
    for node, counts in worker_history_counts.items():
        metrics = worker_metrics.setdefault(node, {
            "Node": node,
            "Busy_ms": 0.0,
            "Requests": 0,
            "Received": 0,
            "Passed": 0,
            "Executed": 0,
            "Capacity": 1,
        })
        metrics["Received"] = counts["receive"]
        metrics["Passed"] = counts["pass"]
        metrics["Executed"] = counts["started"]
    if not sim_info["workers"]:
        sim_info["total_capacity"] = 0

    response_rows = list(request_metrics.values())
    successful = [row for row in response_rows if row["Result"] == "ok"]
    sim_info["total_requests"] = len(response_rows)
    sim_info["completed_requests"] = len(response_rows)
    sim_info["successful_requests"] = len(successful)
    sim_info["failed_requests"] = len(response_rows) - len(successful)
    if successful:
        sim_info["avg_response_time_ms"] = sum(
            row["ResponseTime_ms"] for row in successful
        ) / len(successful)
        sim_info["avg_hop_count"] = sum(
            row["HopCount"] for row in successful
        ) / len(successful)

    first_received = min(
        (
            row["FirstReceived"] for row in response_rows
            if row["FirstReceived"] is not None
        ),
        default=min((row["Start"] for row in response_rows), default=None),
    )
    for row in response_rows:
        origin = first_received or row["Start"]
        row["Elapsed_s"] = max(0.0, (row["Time"] - origin).total_seconds())

    measured_execution_ids = {
        interval["Request"] for interval in worker_intervals if interval["Request"]
    }
    for request_id, execution in history_execution.items():
        if request_id not in request_metrics or not {"exec_time", "fin_time"} <= execution.keys():
            continue
        if request_id in measured_execution_ids:
            continue
        duration_ms = max(
            0.0, (execution["fin_time"] - execution["exec_time"]).total_seconds() * 1000
        )
        worker_intervals.append({
            "Node": execution["node"],
            "Request": request_id,
            "Start": execution["exec_time"],
            "End": execution["fin_time"],
            "Busy_ms": duration_ms,
        })
        measured_execution_ids.add(request_id)
        metrics = worker_metrics.setdefault(execution["node"], {
            "Node": execution["node"],
            "Busy_ms": 0.0,
            "Requests": 0,
            "Received": 0,
            "Passed": 0,
            "Executed": 0,
            "Capacity": 1,
        })
        metrics["Busy_ms"] += duration_ms
        metrics["Requests"] += 1

    hop_rows = []
    overhead_rows = []
    for row in response_rows:
        execution = history_execution.get(row["Request"], {})
        worker = execution.get("node")
        calc_ms = 0.0
        if {"exec_time", "fin_time"} <= execution.keys():
            calc_ms = max(
                0.0, (execution["fin_time"] - execution["exec_time"]).total_seconds() * 1000
            )
        enriched = {
            key: row[key]
            for key in ("Time", "Request", "Elapsed_s", "HopCount", "ResponseTime_ms", "Result")
        }
        enriched["Node"] = worker
        hop_rows.append(enriched)
        overhead_rows.append({
            "Time": row["Time"],
            "Elapsed_s": row["Elapsed_s"],
            "Request": row["Request"],
            "Node": worker or "unknown",
            "Overhead_ms": max(0.0, row["ResponseTime_ms"] - calc_ms),
            "Calculation_ms": calc_ms,
        })

    hop_frame = pd.DataFrame(hop_rows)
    if not hop_frame.empty:
        hop_frame = hop_frame.sort_values("Time")
        hop_frame["AvgHopCount"] = hop_frame["HopCount"].expanding().mean()
        hop_frame["AvgResponseTime_ms"] = hop_frame["ResponseTime_ms"].expanding().mean()

    observation_end = max(
        [row["Time"] for row in response_rows]
        + [item["End"] for item in worker_intervals],
        default=first_received,
    )
    observation_ms = (
        max(0.0, (observation_end - first_received).total_seconds() * 1000)
        if first_received is not None and observation_end is not None
        else 0.0
    )
    for node in worker_nodes:
        worker_metrics.setdefault(node, {
            "Node": node,
            "Busy_ms": 0.0,
            "Requests": 0,
            "Received": 0,
            "Passed": 0,
            "Executed": 0,
            "Capacity": 1,
        })

    worker_utilization = []
    total_capacity = 0
    for node, metrics in sorted(worker_metrics.items()):
        capacity = max(1, metrics["Capacity"])
        total_capacity += capacity
        utilization = (
            metrics["Busy_ms"] / (observation_ms * capacity) * 100
            if observation_ms > 0 else 0.0
        )
        metrics["Utilization_pct"] = min(utilization, 100.0)
        worker_utilization.append(metrics)
    if total_capacity:
        sim_info["total_capacity"] = total_capacity

    intervals_frame = pd.DataFrame(worker_intervals)
    if not intervals_frame.empty and first_received is not None:
        intervals_frame["Elapsed_start_s"] = (
            intervals_frame["Start"] - first_received
        ).dt.total_seconds()
        intervals_frame["Elapsed_end_s"] = (
            intervals_frame["End"] - first_received
        ).dt.total_seconds()

    timeline_frame = pd.DataFrame(timeline_events)
    if not timeline_frame.empty:
        timeline_frame = timeline_frame.sort_values(["Node", "Time"]).reset_index(drop=True)
        queue_counts = {}
        for node, group in timeline_frame.groupby("Node", sort=False):
            queue = 0
            for index, row in group.iterrows():
                if pd.notna(row["QueueCount"]):
                    queue = max(0, int(row["QueueCount"]))
                elif row["Event"] in {"queued", "dequeued", "started"}:
                    queue = max(0, queue + (1 if row["Event"] == "queued" else -1))
                queue_counts[index] = queue
        timeline_frame["QueueCount"] = pd.Series(queue_counts)
        timeline_frame["ActiveTasks"] = timeline_frame.groupby("Node")["Change"].cumsum()
        timeline_frame["Status"] = timeline_frame["ActiveTasks"].map(
            lambda value: "Dolgozik" if value > 0 else "Üresjárat"
        )
    else:
        timeline_frame = pd.DataFrame(columns=[
            "Time", "Node", "ActiveTasks", "QueueCount", "Status", "Event", "Request"
        ])

    activity_frame = pd.DataFrame(task_history)
    if not activity_frame.empty:
        activity_frame = activity_frame[activity_frame["Node"].isin(worker_nodes)]
        activity_frame = activity_frame.sort_values(["Request", "Time"])
    else:
        activity_frame = pd.DataFrame(columns=[
            "Request", "Sequence", "Time", "Event", "Node", "Target",
            "CurrentLoad", "QueueLength",
        ])

    edge_frame = pd.DataFrame(edges)
    if not edge_frame.empty:
        edge_frame = edge_frame.groupby(["source", "target"]).size().reset_index(name="weight")
    else:
        edge_frame = pd.DataFrame(columns=["source", "target", "weight"])

    return {
        "sim_info": sim_info,
        "timeline": timeline_frame,
        "overhead": pd.DataFrame(overhead_rows),
        "hops": hop_frame,
        "topology": edge_frame,
        "worker_utilization": pd.DataFrame(worker_utilization),
        "worker_intervals": intervals_frame,
        "task_history": activity_frame,
        "first_received": first_received,
        "observation_ms": observation_ms,
    }
