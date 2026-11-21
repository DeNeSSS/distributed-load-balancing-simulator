import argparse
import re
from pathlib import Path
from data_loader import load_network_data
from visualizations import (
    create_timeline_dashboard,
    create_topology_graph,
    create_worker_utilization,
    create_overhead_summary,
    create_hops_and_response_time,
    create_response_distribution,
    create_event_activity,
    create_task_history,
    generate_full_dashboard
)

def main():
    parser = argparse.ArgumentParser(description="Generate comprehensive network dashboard v2.")
    parser.add_argument("--dir", default=".", help="Directory containing JSON files")
    args = parser.parse_args()

    print(f"Adatok betöltése a(z) '{args.dir}' könyvtárból...")
    data = load_network_data(args.dir)

    plots = {
        "timeline": create_timeline_dashboard(
            data["timeline"], data["sim_info"]["workers"]
        ),
        "worker_utilization": create_worker_utilization(data["worker_utilization"]),
        "overhead": create_overhead_summary(data["overhead"]),
        "topology": create_topology_graph(data["topology"]),
        "hops_response": create_hops_and_response_time(data["hops"]),
        "response_distribution": create_response_distribution(data["hops"]),
        "event_activity": create_event_activity(data["task_history"]),
        "task_history": create_task_history(data["task_history"]),
    }

    output_dir = Path(__file__).resolve().parent.parent / "plots"
    output_dir.mkdir(parents=True, exist_ok=True)
    measurement_id = Path(args.dir).resolve().name
    parts = {
        "mode": data["sim_info"]["mode"],
        "algorithm": data["sim_info"]["algorithm"],
        "workers": len(data["sim_info"]["workers"]),
        "tasks": data["sim_info"]["total_requests"],
    }
    safe_algorithm = re.sub(r"[^A-Za-z0-9.-]+", "-", parts["algorithm"]).strip("-") or "unknown"
    safe_id = re.sub(r"[^A-Za-z0-9.-]+", "-", measurement_id).strip("-") or "measurement"
    output_file = output_dir / (
        f"{parts['mode']}_{safe_algorithm}_w{parts['workers']}_t{parts['tasks']}_{safe_id}.html"
    )
    print("Riport generálása...")
    generate_full_dashboard(data["sim_info"], plots, output_file)
    print(f"Kész! A riport elérhető: {output_file}")

if __name__ == "__main__":
    main()
