import argparse
import re
from pathlib import Path
from data_loader import load_network_data
from visualizations import (
    create_timeline_dashboard,
    create_topology_graph,
    create_worker_utilization,
    create_worker_request_distribution,
    create_overhead_summary,
    create_hops_and_response_time,
    create_response_distribution,
    create_error_chart,
    create_event_activity,
    create_task_history,
    generate_full_dashboard
)

def main():
    parser = argparse.ArgumentParser(description="Generate comprehensive network dashboard v2.")
    parser.add_argument("--dir", default=".", help="Directory containing JSON files")
    parser.add_argument("-o", "--output", help="Output HTML file (defaults to plots/)")
    args = parser.parse_args()

    print(f"Adatok betöltése a(z) '{args.dir}' könyvtárból...")
    data = load_network_data(args.dir)

    plots = {
        "timeline": create_timeline_dashboard(
            data["timeline"], data["sim_info"]["workers"]
        ),
        "worker_utilization": create_worker_utilization(data["worker_utilization"]),
        "worker_requests": create_worker_request_distribution(data["worker_utilization"]),
        "overhead": create_overhead_summary(data["overhead"]),
        "topology": create_topology_graph(data["topology"]),
        "hops_response": create_hops_and_response_time(data["hops"]),
        "response_distribution": create_response_distribution(data["hops"]),
        "errors": create_error_chart(data["hops"]),
        "event_activity": create_event_activity(data["task_history"]),
        "task_history": create_task_history(data["task_history"]),
    }

    measurement_dir = Path(args.dir).resolve()
    parts = {
        "mode": data["sim_info"]["mode"],
        "algorithm": data["sim_info"]["algorithm"],
        "workers": len(data["sim_info"]["workers"]),
        "tasks": data["sim_info"]["total_requests"],
    }
    safe_algorithm = re.sub(r"[^A-Za-z0-9.-]+", "-", parts["algorithm"]).strip("-") or "unknown"
    report_prefix = (
        f"{parts['mode']}_{safe_algorithm}_w{parts['workers']}_t{parts['tasks']}_"
    )
    measurement_id = measurement_dir.name
    if measurement_id.startswith(report_prefix):
        measurement_id = measurement_id[len(report_prefix):]
    safe_id = re.sub(r"[^A-Za-z0-9.-]+", "-", measurement_id).strip("-") or "measurement"
    report_name = f"{report_prefix}{safe_id}"

    if args.output:
        output_file = Path(args.output).expanduser().resolve()
        output_file.parent.mkdir(parents=True, exist_ok=True)
    else:
        output_dir = Path(__file__).resolve().parent.parent / "plots"
        output_dir.mkdir(parents=True, exist_ok=True)
        output_file = output_dir / f"{report_name}.html"
    print("Riport generálása...")
    generate_full_dashboard(data["sim_info"], plots, output_file)
    print(f"Kész! A riport elérhető: {output_file}")

if __name__ == "__main__":
    main()
