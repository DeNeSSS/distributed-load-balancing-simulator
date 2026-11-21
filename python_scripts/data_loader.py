import json
import pandas as pd
from pathlib import Path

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
    "executing": "started",
    "started": "started",
    "finished": "finished",
}

def parse_time(t_str):
    if not t_str: return None
    return pd.to_datetime(t_str)

def normalize_event(event):
    return EVENT_TYPES.get(str(event).lower(), str(event).lower())

def load_network_data(directory="."):
    hop_data = []
    queue_data = []
    overhead_data = []
    timeline_events = []
    edges = []
    worker_metrics = {}
    task_history = []
    history_execution = {}

    pathlist = list(Path(directory).rglob('*.json'))
    gen_requests = {}
    worker_requests = {}
    
    sim_info = {
        "workers": set(),
        "load_balancer": "Nincs / Elosztott",
        "mode": "distributed",
        "algorithm": "Ismeretlen",
        "task_type": "Ismeretlen",
        "total_requests": 0,
        "successful_requests": 0,
        "failed_requests": 0,
        "avg_hop_count": 0,
        "avg_response_time_ms": 0,
        "total_capacity": 0
    }

    for path in pathlist:
        try:
            with open(path, 'r', encoding='utf-8') as f:
                data = json.load(f)
        except Exception:
            continue

        component = data.get("component")
        node = data.get("node", "")
        node_name = node.split('@')[0]
        state = data.get("state", {})
        spec = state.get("server_spec", {})

        if "load_balancer" in node_name:
            sim_info["load_balancer"] = "Dedikált"
            if "load_balancer" in spec:
                sim_info["algorithm"] = spec["load_balancer"].split(".")[-1]
            if "load_balancer_mode" in spec:
                sim_info["mode"] = str(spec["load_balancer_mode"])
            if "task" in spec:
                sim_info["task_type"] = spec["task"].split(".")[-1]

        elif "worker" in node_name:
            sim_info["workers"].add(node_name)
            sim_info["total_capacity"] += int(spec.get("max_load", 1))
            if sim_info["algorithm"] == "Ismeretlen" and "load_balancer" in spec:
                sim_info["algorithm"] = spec["load_balancer"].split(".")[-1]
            if sim_info["task_type"] == "Ismeretlen" and "task" in spec:
                sim_info["task_type"] = spec["task"].split(".")[-1]

        if "worker" in node_name or "load_balancer" in node_name:
            work_log = state.get("statistics_data", {}).get("work_log", [])
            received_times = {}
            for item in work_log:
                if len(item) >= 3:
                    action, t_str, req_id = item[0], item[1], item[2]
                    t = parse_time(t_str)

                    queue_count = item[3] if len(item) >= 4 and isinstance(item[3], int) else None
                    event = normalize_event(action)
                    if event in {"receive", "queued", "dequeued", "started", "pass", "finished"}:
                        change = 1 if event in {"receive", "started"} else -1 if event == "finished" else 0
                        timeline_events.append({"Time": t, "Node": node_name, "Change": change, "QueueCount": queue_count, "Request": req_id, "Event": event})
                        if event == "receive":
                            received_times[req_id] = t

            if "worker" in node_name:
                executed = state.get("statistics_data", {}).get("executed_requests", [])
                for item in work_log:
                    if len(item)>=3 and item[0] == "executed":
                        req_id = item[2]
                        if req_id in received_times:
                            exec_t = parse_time(item[1])
                            queue_data.append({"Time": exec_t, "Node": node_name, "Wait_ms": (exec_t - received_times[req_id]).total_seconds() * 1000})

                for item in executed:
                    if len(item) >= 3:
                        exec_time, fin_time, req_data = item[0], item[1], item[2]
                        req_id = req_data.get("id")
                        worker_requests[req_id] = {"node": node_name, "exec_time": parse_time(exec_time), "fin_time": parse_time(fin_time)}
                        edges.append({"source": "load_balancer", "target": node_name, "req": req_id})
                        worker_metrics.setdefault(node_name, {"busy_ms": 0.0, "requests": 0})
                        worker_metrics[node_name]["busy_ms"] += (parse_time(fin_time) - parse_time(exec_time)).total_seconds() * 1000
                        worker_metrics[node_name]["requests"] += 1

            request_queue = state.get("request_queue", [])
            if request_queue:
                snapshot_time = max(
                    (event["Time"] for event in timeline_events if event["Node"] == node_name),
                    default=pd.Timestamp.now(tz="UTC")
                )
                timeline_events.append({
                    "Time": snapshot_time,
                    "Node": node_name,
                    "Change": 0,
                    "QueueCount": len(request_queue),
                    "Request": "queue snapshot",
                    "Event": "queue snapshot"
                })

        elif component == "Generator":
            requests = state.get("requests", {})
            sim_info["total_requests"] = len(requests)
            total_response_time = 0
            total_hops = 0

            for req_id, req_data in requests.items():
                meta = req_data.get("metadata", {})
                result = meta.get("result", "ok")
                if result == "ok":
                    sim_info["successful_requests"] += 1
                else:
                    sim_info["failed_requests"] += 1

                if "start_time" in meta and "end_time" in meta:
                    start = parse_time(meta["start_time"])
                    end = parse_time(meta["end_time"])
                    hop = meta.get("hop_count", 0)
                    total_hops += hop
                    resp_time = (end - start).total_seconds() * 1000
                    total_response_time += resp_time

                    hop_data.append({"Time": start, "Request": req_id, "HopCount": hop, "ResponseTime_ms": resp_time, "Result": result})
                    for sequence, history_entry in enumerate(meta.get("history", []), start=1):
                        event_time = parse_time(history_entry.get("timestamp"))
                        if event_time is not None:
                            task_history.append({
                                "Request": req_id,
                                "Sequence": sequence,
                                "Time": event_time,
                                "Event": normalize_event(history_entry.get("event", "unknown")),
                                "Node": str(history_entry.get("node", "")).split("@")[0],
                                "Target": str(history_entry.get("target", "")).split("@")[0],
                                "CurrentLoad": history_entry.get("current_load"),
                                "QueueLength": history_entry.get("queue_length"),
                            })
                            history_node = str(history_entry.get("node", "")).split("@")[0]
                            history_target = str(history_entry.get("target", "")).split("@")[0]
                            event = normalize_event(history_entry.get("event", "unknown"))
                            if "worker" in history_node:
                                execution = history_execution.setdefault(req_id, {})
                                if event == "started":
                                    execution.update(node=history_node, exec_time=event_time)
                                elif event == "finished" and execution.get("node") == history_node:
                                    execution["fin_time"] = event_time
                            for discovered_node in (history_node, history_target):
                                if "worker" in discovered_node:
                                    sim_info["workers"].add(discovered_node)
                            if event == "pass" and history_target:
                                edges.append({
                                    "source": history_node,
                                    "target": history_target,
                                    "req": req_id,
                                })
                            timeline_events.append({
                                "Time": event_time,
                                "Node": str(history_entry.get("node", "")).split("@")[0],
                                "Change": 0,
                                "QueueCount": history_entry.get("queue_length"),
                                "Request": req_id,
                                "Event": event,
                            })
                    gen_requests[req_id] = {"start": start, "end": end}
                    timeline_events.append({"Time": start, "Node": "generator", "Change": 0, "QueueCount": None, "Request": req_id, "Event": "submit"})
                    timeline_events.append({"Time": end, "Node": "generator", "Change": 0, "QueueCount": None, "Request": req_id, "Event": "finished"})
                    edges.append({"source": "generator", "target": "load_balancer", "req": req_id})

            if sim_info["successful_requests"] > 0:
                sim_info["avg_response_time_ms"] = total_response_time / sim_info["successful_requests"]
                sim_info["avg_hop_count"] = total_hops / sim_info["successful_requests"]

    for req_id, execution in history_execution.items():
        if {"node", "exec_time", "fin_time"} <= execution.keys() and req_id not in worker_requests:
            worker_requests[req_id] = execution
            worker_metrics.setdefault(execution["node"], {"busy_ms": 0.0, "requests": 0})
            worker_metrics[execution["node"]]["busy_ms"] += (
                execution["fin_time"] - execution["exec_time"]
            ).total_seconds() * 1000
            worker_metrics[execution["node"]]["requests"] += 1

    for req_id, g_req in gen_requests.items():
        if req_id in worker_requests:
            w_req = worker_requests[req_id]
            total_time = (g_req["end"] - g_req["start"]).total_seconds() * 1000
            calc_time = (w_req["fin_time"] - w_req["exec_time"]).total_seconds() * 1000
            overhead = max(0, total_time - calc_time)
            overhead_data.append({"Request": req_id, "Node": w_req["node"], "Overhead_ms": overhead, "Calculation_ms": calc_time})

    df_timeline = pd.DataFrame(timeline_events).sort_values(["Node", "Time"])
    if not df_timeline.empty:
        queue_deltas = {"queued": 1, "dequeued": -1, "started": -1}
        df_timeline["_sequence"] = range(len(df_timeline))
        df_timeline = df_timeline.sort_values(["Node", "Time", "_sequence"])
        queue_counts = {}
        for node, group in df_timeline.groupby("Node", sort=False):
            queue = 0
            for index, row in group.iterrows():
                if pd.notna(row["QueueCount"]):
                    queue = max(0, int(row["QueueCount"]))
                else:
                    queue = max(0, queue + queue_deltas.get(row["Event"], 0))
                queue_counts[index] = queue
        df_timeline["QueueCount"] = pd.Series(queue_counts)
        df_timeline["ActiveTasks"] = df_timeline.groupby("Node")["Change"].cumsum()
        df_timeline["Status"] = df_timeline["ActiveTasks"].map(
            lambda value: "Dolgozik" if value > 0 else "Üresjárat"
        )
        df_timeline = df_timeline.drop(columns=["_sequence"])
    else:
        df_timeline = pd.DataFrame(columns=["Time", "Node", "ActiveTasks", "QueueCount", "Status"])

    hop_frame = pd.DataFrame(hop_data)
    if not hop_frame.empty:
        hop_frame = hop_frame.sort_values("Time")
        hop_frame["AvgHopCount"] = hop_frame["HopCount"].expanding().mean()
        hop_frame["AvgResponseTime_ms"] = hop_frame["ResponseTime_ms"].expanding().mean()

    all_times = pd.concat(
        [df_timeline["Time"], hop_frame["Time"] if not hop_frame.empty else pd.Series(dtype="datetime64[ns]")]
    ).dropna()
    observation_ms = (
        (all_times.max() - all_times.min()).total_seconds() * 1000
        if len(all_times) > 1 else 0
    )
    worker_utilization = []
    for node, metrics in sorted(worker_metrics.items()):
        utilization = (metrics["busy_ms"] / observation_ms * 100) if observation_ms > 0 else 0
        worker_utilization.append({
            "Node": node,
            "Busy_ms": metrics["busy_ms"],
            "Requests": metrics["requests"],
            "Utilization_pct": min(utilization, 100)
        })

    df_edges = pd.DataFrame(edges)
    if not df_edges.empty:
        edge_weights = df_edges.groupby(["source", "target"]).size().reset_index(name="weight")
    else:
        edge_weights = pd.DataFrame(columns=["source", "target", "weight"])

    task_history_frame = pd.DataFrame(task_history)
    if not task_history_frame.empty:
        task_history_frame = task_history_frame.sort_values(["Request", "Time"])
    else:
        task_history_frame = pd.DataFrame(
            columns=[
                "Request", "Sequence", "Time", "Event", "Node",
                "Target", "CurrentLoad", "QueueLength",
            ]
        )

    return {
        "sim_info": sim_info,
        "timeline": df_timeline,
        "overhead": pd.DataFrame(overhead_data),
        "hops": hop_frame,
        "queue": pd.DataFrame(queue_data),
        "topology": edge_weights,
        "worker_utilization": pd.DataFrame(worker_utilization),
        "task_history": task_history_frame
    }
