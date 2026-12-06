import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import pandas as pd

import comparison_report
from comparison_report import (
    _parse_selection,
    _measurement_label,
    create_comparison_figures,
    discover_measurements,
    load_measurement_data,
    main as comparison_main,
    _select_indices_from_argument,
    write_comparison_report,
)
from data_loader import load_network_data
from visualizations import (
    create_event_activity,
    create_error_chart,
    create_hops_and_response_time,
    create_overhead_summary,
    create_response_distribution,
    create_timeline_dashboard,
    create_worker_request_distribution,
    create_worker_utilization,
    generate_full_dashboard,
)


def _record(component, node, state):
    return {"component": component, "node": node, "state": state}


class MeasurementPlottingTest(unittest.TestCase):
    def setUp(self):
        self.temporary_directory = tempfile.TemporaryDirectory()
        self.root = Path(self.temporary_directory.name)
        self.run_dir = self.root / "classic" / "round_robin" / "small" / "repeat-01"
        self.run_dir.mkdir(parents=True)

        worker_node = "run_worker1@host"
        lb_node = "run_lb@host"
        request = {
            "id": "request-1",
            "metadata": {
                "start_time": "2026-01-01T00:00:00.000000Z",
                "end_time": "2026-01-01T00:00:01.100000Z",
                "hop_count": 1,
                "result": "ok",
                "history": [
                    {"event": "received", "node": lb_node, "timestamp": "2026-01-01T00:00:00.100000Z"},
                    {"event": "delegated", "node": lb_node, "target": worker_node, "timestamp": "2026-01-01T00:00:00.150000Z"},
                    {"event": "received", "node": worker_node, "timestamp": "2026-01-01T00:00:00.200000Z"},
                    {"event": "executing", "node": worker_node, "timestamp": "2026-01-01T00:00:00.300000Z"},
                    {"event": "finished", "node": worker_node, "timestamp": "2026-01-01T00:00:00.400000Z"},
                ],
            },
        }
        files = {
            "run_g.json": _record("Generator", "run_g@host", {
                "requests": {"request-1": request},
            }),
            "run_lb.json": _record("ServerNode.GenServer", lb_node, {
                "server_spec": {
                    "load_balancer": "Elixir.LoadBalancer.RoundRobin",
                    "load_balancer_mode": "classic",
                    "task": "Elixir.Request.Task.Timer",
                    "max_load": 1,
                },
                "statistics_data": {},
            }),
            "run_worker1.json": _record("ServerNode.GenServer", worker_node, {
                "server_spec": {
                    "load_balancer": "Elixir.LoadBalancer.NoLoadBalance",
                    "load_balancer_mode": "distributed",
                    "task": "Elixir.Request.Task.Timer",
                    "max_load": 2,
                },
                "statistics_data": {
                    "work_log": [
                        ["received", "2026-01-01T00:00:00.200000Z", "request-1", 0],
                        ["passed", "2026-01-01T00:00:00.250000Z", "request-1", 0],
                        ["executed", "2026-01-01T00:00:00.300000Z", "request-1", 0],
                        ["finished", "2026-01-01T00:00:00.400000Z", "request-1", 0],
                    ],
                },
            }),
        }
        for filename, record in files.items():
            (self.run_dir / filename).write_text(json.dumps(record), encoding="utf-8")

    def tearDown(self):
        self.temporary_directory.cleanup()

    def test_loads_nested_measurement_and_worker_metrics(self):
        data = load_network_data(self.root)

        self.assertEqual(data["sim_info"]["total_requests"], 1)
        self.assertEqual(data["sim_info"]["algorithm"], "RoundRobin")
        self.assertEqual(data["sim_info"]["workers"], ["run_worker1"])
        self.assertEqual(data["worker_utilization"].iloc[0]["Received"], 1)
        self.assertEqual(data["worker_utilization"].iloc[0]["Passed"], 0)
        self.assertEqual(data["worker_utilization"].iloc[0]["Executed"], 1)
        self.assertEqual(data["worker_utilization"].iloc[0]["Busy_ms"], 100.0)
        self.assertEqual(data["hops"].iloc[0]["Elapsed_s"], 1.0)
        self.assertEqual(data["overhead"].iloc[0]["Overhead_ms"], 1000.0)
        self.assertEqual(set(data["task_history"]["Node"]), {"run_worker1"})

    def test_infers_mode_and_algorithm_from_nested_directory_names(self):
        (self.run_dir / "run_lb.json").unlink()
        data = load_network_data(self.run_dir)

        self.assertEqual(data["sim_info"]["mode"], "classic")
        self.assertEqual(data["sim_info"]["algorithm"], "round_robin")

    def test_discovers_runs_and_generates_comparison_charts(self):
        candidates = discover_measurements(self.root)
        self.assertEqual(candidates, [self.run_dir])

        data = load_network_data(self.run_dir)
        second_data = {
            **data,
            "hops": data["hops"].copy(),
        }
        second_data["hops"]["ResponseTime_ms"] *= 2
        second_data["hops"].loc[second_data["hops"].index[0], "Result"] = "error"
        selected = [(self.run_dir.name, data), ("repeat-02", second_data)]
        metrics = ["response_time", "hop_count", "overhead", "utilization"]
        figures = create_comparison_figures(selected, metrics)
        distribution_figures = {
            "initial_distribution_max_deviation",
            "initial_distribution_mean_deviation",
        }
        self.assertEqual(set(figures), {*metrics, "errors", *distribution_figures})
        self.assertTrue(all(len(figures[metric].data) == 2 for metric in metrics))
        self.assertEqual(figures["response_time"].layout.margin.b, 115)
        self.assertEqual(figures["response_time"].layout.legend.y, -0.3)
        self.assertTrue(all(
            len(figures[metric].data[0].x) == 2
            for metric in distribution_figures
        ))
        error_figure = figures["errors"]
        self.assertEqual(error_figure.data[0].type, "bar")
        self.assertEqual(list(error_figure.data[0].y), [0, 0])
        self.assertEqual(error_figure.layout.title.text, "Befejezetlen kérések")

        report_path = write_comparison_report(
            selected, metrics, self.root / "report.html"
        )
        self.assertTrue(report_path.is_file())
        report_html = report_path.read_text(encoding="utf-8")
        self.assertIn("Mérések összehasonlítása", report_html)
        self.assertEqual(report_html.count('class="plotly-graph-div"'), len(figures))

    def test_measurement_label_drops_timestamp_and_repeat_suffix(self):
        measurement = (
            self.root
            / "id_hash_classic_20261205T150319Z"
            / "mixed-100"
            / "repeat-01"
        )

        self.assertEqual(
            _measurement_label(measurement, self.root),
            "id_hash_classic_mixed-100",
        )

    def test_worker_distribution_compares_first_worker_and_executor_by_capacity(self):
        data = load_network_data(self.run_dir)
        data["worker_utilization"] = pd.DataFrame([
            {"Node": "worker-a", "Capacity": 1},
            {"Node": "worker-b", "Capacity": 2},
            {"Node": "worker-c", "Capacity": 1},
        ])
        data["task_history"] = pd.DataFrame([
            {"Request": "request-1", "Sequence": 1, "Node": "worker-a", "Event": "receive"},
            {"Request": "request-1", "Sequence": 2, "Node": "worker-b", "Event": "receive"},
            {"Request": "request-2", "Sequence": 1, "Node": "worker-a", "Event": "receive"},
            {"Request": "request-3", "Sequence": 1, "Node": "worker-a", "Event": "receive"},
            {"Request": "request-4", "Sequence": 1, "Node": "worker-b", "Event": "pass"},
            {"Request": "request-1", "Sequence": 3, "Node": "worker-a", "Event": "started"},
            {"Request": "request-2", "Sequence": 2, "Node": "worker-b", "Event": "started"},
            {"Request": "request-3", "Sequence": 2, "Node": "worker-a", "Event": "started"},
            {"Request": "request-1", "Sequence": 4, "Node": "worker-b", "Event": "started"},
        ])

        received_maximum, received_average = comparison_report._worker_distribution_deviations(
            data, "receive"
        )
        executed_maximum, executed_average = comparison_report._worker_distribution_deviations(
            data, "started"
        )

        self.assertAlmostEqual(received_maximum, 200)
        self.assertAlmostEqual(received_average, 400 / 3)
        self.assertAlmostEqual(executed_maximum, 140)
        self.assertAlmostEqual(executed_average, 280 / 3)

        figures = create_comparison_figures([("run", data)], [])
        max_figure = figures["initial_distribution_max_deviation"]
        average_figure = figures["initial_distribution_mean_deviation"]
        self.assertEqual(len(max_figure.data), 2)
        self.assertEqual(max_figure.layout.yaxis.title.text, "Relatív eltérés az átlagtól (%)")
        self.assertEqual(max_figure.layout.margin.t, 110)
        self.assertEqual(max_figure.layout.margin.b, 165)
        self.assertEqual(max_figure.layout.height, 520)
        self.assertEqual(max_figure.layout.legend.y, 1.08)
        self.assertIn("relatív", max_figure.layout.title.text.lower())
        self.assertIn("relatív", average_figure.layout.title.text.lower())
        self.assertEqual(max_figure.data[0].name, "Kezdeti kiosztás (első worker-fogadás)")
        self.assertEqual(max_figure.data[1].name, "Tényleges végrehajtás")
        self.assertAlmostEqual(
            max_figure.data[0].y[0],
            received_maximum,
        )
        self.assertAlmostEqual(
            max_figure.data[1].y[0],
            executed_maximum,
        )
        self.assertAlmostEqual(
            average_figure.data[0].y[0],
            received_average,
        )
        self.assertAlmostEqual(
            average_figure.data[1].y[0],
            executed_average,
        )

    def test_worker_distribution_is_unavailable_without_requested_events(self):
        data = load_network_data(self.run_dir)
        data["task_history"] = pd.DataFrame(columns=["Request", "Sequence", "Node", "Event"])

        self.assertEqual(
            comparison_report._worker_distribution_deviations(data, "receive"),
            (None, None),
        )
        figure = create_comparison_figures([("run", data)], [])[
            "initial_distribution_mean_deviation"
        ]
        self.assertEqual(figure.data[0].y[0], None)
        self.assertEqual(figure.data[1].y[0], None)
        self.assertEqual(figure.layout.annotations[0].text, "n/a")

    def test_parses_inclusive_measurement_ranges(self):
        self.assertEqual(
            _parse_selection("1-3,5,3", 5, allow_ranges=True),
            [0, 1, 2, 4],
        )
        self.assertEqual(_select_indices_from_argument("1-3,5", list(range(5))), [0, 1, 2, 4])
        for invalid in ("3-1", "1-6", "1-x"):
            with self.subTest(invalid=invalid):
                with self.assertRaises(ValueError):
                    _parse_selection(invalid, 5, allow_ranges=True)
        with self.assertRaises(ValueError):
            _parse_selection("1-3", 5)

    def test_reuses_measurement_cache_until_deleted(self):
        with patch(
            "comparison_report.load_network_data",
            wraps=load_network_data,
        ) as load_source:
            original = load_measurement_data(self.run_dir)
            cached = load_measurement_data(self.run_dir)

        cache_path = self.run_dir / ".distlb_measurement_cache"
        self.assertTrue(cache_path.is_file())
        load_source.assert_called_once_with(self.run_dir.resolve())
        for key in (
            "timeline",
            "overhead",
            "hops",
            "topology",
            "worker_utilization",
            "worker_intervals",
            "task_history",
        ):
            with self.subTest(frame=key):
                pd.testing.assert_frame_equal(original[key], cached[key])
        self.assertEqual(original["sim_info"], cached["sim_info"])
        self.assertEqual(original["first_received"], cached["first_received"])
        self.assertEqual(original["observation_ms"], cached["observation_ms"])

        cache_path.unlink()
        with patch(
            "comparison_report.load_network_data",
            wraps=load_network_data,
        ) as reload_source:
            load_measurement_data(self.run_dir)
        reload_source.assert_called_once_with(self.run_dir.resolve())

    def test_collects_run_and_metric_choices_before_loading_data(self):
        second_run = self.root / "classic" / "round_robin" / "small" / "repeat-02"
        second_run.mkdir(parents=True)
        (self.run_dir / "another_g.json").write_text("{}", encoding="utf-8")
        (second_run / "run_g.json").write_text("{}", encoding="utf-8")
        output = self.root / "comparison.html"
        with patch(
            "sys.argv",
            ["comparison_report.py", "--dir", str(self.root), "--output", str(output)],
        ), patch("builtins.input", side_effect=["1-2", "1"]) as input_fn:
            def load_after_selections(_directory):
                self.assertEqual(input_fn.call_count, 2)
                return {}

            with patch(
                "comparison_report.load_measurement_data",
                side_effect=load_after_selections,
            ) as load_data, patch(
                "comparison_report.write_comparison_report",
                return_value=output,
            ):
                comparison_main()

        self.assertEqual(load_data.call_count, 2)

    def test_builds_single_measurement_dashboard(self):
        data = load_network_data(self.root)
        plots = {
            "timeline": create_timeline_dashboard(
                data["timeline"], data["sim_info"]["workers"]
            ),
            "worker_utilization": create_worker_utilization(data["worker_utilization"]),
            "worker_requests": create_worker_request_distribution(data["worker_utilization"]),
            "overhead": create_overhead_summary(data["overhead"]),
            "hops_response": create_hops_and_response_time(data["hops"]),
            "response_distribution": create_response_distribution(data["hops"]),
            "errors": create_error_chart(data["hops"]),
            "event_activity": create_event_activity(data["task_history"]),
        }
        self.assertTrue(all(figure is not None for figure in plots.values()))
        self.assertEqual(
            plots["errors"].layout.title.text,
            "Hibák alakulása · 0 sikertelen kérés",
        )
        failed_hops = data["hops"].copy()
        failed_hops.loc[failed_hops.index[0], "Result"] = "error"
        failed_figure = create_error_chart(failed_hops)
        self.assertEqual(list(failed_figure.data[0].y), [0, 1])
        self.assertEqual(
            failed_figure.layout.title.text,
            "Hibák alakulása · 1 sikertelen kérés",
        )
        output = self.root / "dashboard.html"
        generate_full_dashboard(data["sim_info"], plots, output)
        self.assertIn("Szimuláció áttekintés", output.read_text(encoding="utf-8"))
        self.assertIn("data-chart-name='errors'", output.read_text(encoding="utf-8"))


if __name__ == "__main__":
    unittest.main()
