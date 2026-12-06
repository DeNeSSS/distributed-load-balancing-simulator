import plotly.graph_objects as go
from plotly.subplots import make_subplots
import pandas as pd
import networkx as nx

COLORS = {
    "working": "#2563eb",
    "idle": "#94a3b8",
    "queue": "#f59e0b",
    "calculation": "#2563eb",
    "overhead": "#ef553b",
    "submit": "#8b5cf6",
    "receive": "#2563eb",
    "pass": "#f59e0b",
    "queued": "#db2777",
    "dequeued": "#be185d",
    "started": "#0891b2",
    "finished": "#16a34a",
}

def enable_time_navigation(fig):
    fig.update_xaxes(
        rangeslider=dict(visible=False),
        showgrid=True,
        gridcolor="#e2e8f0",
    )
    fig.update_yaxes(fixedrange=True)
    return fig

def create_header_html(sim_info):
    cards = [
        ("Összes kérés", sim_info["total_requests"], ""),
        ("Sikeres", sim_info["successful_requests"], "success"),
        ("Sikertelen", sim_info["failed_requests"], "failure"),
        ("Átlagos válaszidő", f"{sim_info['avg_response_time_ms']:.2f} ms", ""),
        ("Átlagos hop count", f"{sim_info['avg_hop_count']:.2f}", ""),
    ]
    card_html = "".join(
        f"<div class='metric-card {kind}'><span>{label}</span><strong>{value}</strong></div>"
        for label, value, kind in cards
    )
    html = f"""
    <section class="summary">
        <div class="summary-heading">
            <div>
                <h2>Szimuláció áttekintés</h2>
                <p>{sim_info['algorithm']} · {sim_info['task_type']} · {len(sim_info['workers'])} worker · kapacitás: {sim_info['total_capacity']}</p>
            </div>
            <span class="badge">{sim_info['load_balancer']}</span>
        </div>
        <div class="metric-grid">{card_html}</div>
    </section>
    """
    return html

def create_timeline_dashboard(df_timeline, workers=None):
    if df_timeline.empty:
        return None

    observed_nodes = set(df_timeline["Node"].unique())
    worker_nodes = set(workers or ()) | {
        node for node in observed_nodes if "worker" in node
    }
    nodes = ["generator", "load_balancer"] + sorted(worker_nodes)
    y_by_node = {node: len(nodes) - index for index, node in enumerate(nodes)}
    fig = go.Figure()
    x_min, x_max = df_timeline["Time"].min(), df_timeline["Time"].max()
    if x_min == x_max:
        x_max = x_min + pd.Timedelta(milliseconds=1)
    for node in nodes:
        node_rows = df_timeline[df_timeline["Node"] == node].sort_values("Time")
        y = y_by_node[node]
        fig.add_trace(go.Scatter(
            x=[x_min, x_max], y=[y, y], mode="lines",
            line=dict(color="#cbd5e1", width=2), showlegend=False,
            hoverinfo="skip"
        ))
        if not node_rows.empty:
            for event in ("submit", "receive", "pass", "queued", "dequeued", "started", "finished"):
                event_rows = node_rows[node_rows["Event"] == event]
                if event_rows.empty:
                    continue
                customdata = event_rows[["ActiveTasks", "QueueCount", "Status", "Event", "Request"]]
                fig.add_trace(go.Scatter(
                    x=event_rows["Time"], y=[y] * len(event_rows), mode="markers",
                    name=event, legendgroup=event, showlegend=(node == nodes[0]),
                    meta={"event_type": event},
                    marker=dict(
                        size=14,
                        color=COLORS[event],
                        line=dict(color="white", width=1),
                    ),
                    customdata=customdata,
                    hovertemplate=(
                        f"<b>{node}</b><br>%{{x|%H:%M:%S.%L}}<br>"
                        "Dolgozó taskok: %{customdata[0]}<br>"
                        "Sorban: %{customdata[1]}<br>"
                        "Állapot: %{customdata[2]}<br>"
                        "Esemény: %{customdata[3]}<br>"
                        "Kérés: %{customdata[4]}<extra></extra>"
                    ),
                ))

    fig.update_layout(
        title="Központi dashboard · node-ok állapota és delegálási útvonal",
        height=max(360, 110 + 70 * len(nodes)),
        plot_bgcolor="white",
        hovermode="closest",
        margin=dict(l=150, r=30, t=70, b=45),
        xaxis=dict(title="Idő", showgrid=True, gridcolor="#e2e8f0"),
        yaxis=dict(
            tickmode="array", tickvals=list(y_by_node.values()), ticktext=list(y_by_node.keys()),
            showgrid=False, zeroline=False, range=[0.5, len(nodes) + 0.5],
        ),
    )
    return enable_time_navigation(fig)

def create_topology_graph(df_edges):
    if df_edges.empty:
        return None
    G = nx.DiGraph()
    max_weight = 1
    for _, row in df_edges.iterrows():
        w = row["weight"]
        if w > max_weight:
            max_weight = w
        G.add_edge(row["source"], row["target"], weight=w)

    pos = {}
    nodes = list(G.nodes())
    workers = sorted([n for n in nodes if "worker" in n])
    special_nodes = [node for node in ("generator", "load_balancer") if node in nodes]
    for index, node in enumerate(special_nodes):
        pos[node] = (0 if node == "generator" else 1, 0.5)
    for i, worker in enumerate(workers):
        pos[worker] = (2, i / max(1, len(workers) - 1) if len(workers) > 1 else 0.5)
    remaining = [node for node in nodes if node not in pos]
    for i, node in enumerate(remaining):
        pos[node] = (1, i / max(1, len(remaining) - 1) if len(remaining) > 1 else 0.5)

    edge_traces = []
    for u, v in G.edges():
        x0, y0 = pos[u]
        x1, y1 = pos[v]
        weight = G.edges[u, v]["weight"]
        edge_traces.append(go.Scatter(
            x=[x0, x1, None], y=[y0, y1, None],
            line=dict(width=1 + (weight / max_weight) * 5, color="#64748b"),
            hoverinfo="text", text=f"{u} → {v}: {weight} feladat", mode="lines",
        ))

    node_trace = go.Scatter(
        x=[pos[node][0] for node in G.nodes()],
        y=[pos[node][1] for node in G.nodes()],
        mode="markers+text", text=list(G.nodes()), textposition="top center",
        hoverinfo="text", marker=dict(size=30, color="#bfdbfe", line=dict(width=2, color="#334155")),
    )
    fig = go.Figure(data=edge_traces + [node_trace])
    fig.update_layout(
        title="Delegálási útvonalak · a vonal vastagsága a kérésszámot jelzi",
        showlegend=False, xaxis=dict(visible=False), yaxis=dict(visible=False),
        plot_bgcolor="white", margin=dict(l=40, r=40, t=55, b=40), height=360,
    )
    return fig

def create_worker_utilization(df_utilization):
    if df_utilization.empty:
        return None
    fig = go.Figure(go.Bar(
        x=df_utilization["Node"], y=df_utilization["Utilization_pct"],
        text=df_utilization["Utilization_pct"].map(lambda value: f"{value:.1f}%"),
        textposition="outside", marker_color=COLORS["working"],
        customdata=df_utilization[["Requests", "Busy_ms"]],
        hovertemplate=(
            "<b>%{x}</b><br>Kihasználtság: %{y:.1f}%<br>"
            "Végrehajtott kérések: %{customdata[0]}<br>"
            "Dolgozott idő: %{customdata[1]:.1f} ms<extra></extra>"
        ),
    ))
    fig.update_layout(
        title="Worker kihasználtság", yaxis_title="Kihasználtság (%)",
        yaxis=dict(range=[0, 105], ticksuffix="%"), plot_bgcolor="white",
        margin=dict(t=65, b=55), height=380,
    )
    return fig

def create_worker_request_distribution(df_utilization):
    if df_utilization.empty:
        return None

    fig = go.Figure()
    for column, label, color in (
        ("Received", "Kapott", "#2563eb"),
        ("Passed", "Továbbadott", "#f59e0b"),
        ("Executed", "Végrehajtott", "#16a34a"),
    ):
        fig.add_trace(go.Bar(
            x=df_utilization["Node"],
            y=df_utilization[column],
            name=label,
            marker_color=color,
            hovertemplate=f"<b>%{{x}}</b><br>{label}: %{{y}}<extra></extra>",
        ))

    fig.update_layout(
        title="Workerenkénti kéréselosztás",
        barmode="group",
        xaxis_title="Worker",
        yaxis_title="Kérések száma",
        plot_bgcolor="white",
        margin=dict(t=65, b=70),
        height=380,
        legend=dict(orientation="h", y=1.08, x=0),
    )
    return fig

def create_overhead_summary(df_overhead):
    if df_overhead.empty:
        return None
    summary = df_overhead.groupby("Node", as_index=False)[["Overhead_ms", "Calculation_ms"]].sum()
    fig = go.Figure()
    fig.add_trace(go.Bar(
        x=summary["Node"], y=summary["Calculation_ms"], name="Számítás",
        marker_color=COLORS["calculation"],
    ))
    fig.add_trace(go.Bar(
        x=summary["Node"], y=summary["Overhead_ms"], name="Rezsiköltség / overhead",
        marker_color=COLORS["overhead"],
    ))
    fig.update_layout(
        title="Rezsiköltség · összesített időkomponensek",
        barmode="stack", yaxis_title="Idő (ms)", plot_bgcolor="white",
        margin=dict(t=65, b=55), height=380,
        legend=dict(orientation="h", y=1.08, x=0),
    )
    return fig

def create_hops_and_response_time(df_hops):
    if df_hops.empty:
        return None
    df_hops = df_hops.sort_values("Time")
    rolling_window = min(20, len(df_hops))
    df_hops["RollingResponseTime_ms"] = df_hops["ResponseTime_ms"].rolling(
        rolling_window, min_periods=1
    ).mean()
    df_hops["RollingHopCount"] = df_hops["HopCount"].rolling(
        rolling_window, min_periods=1
    ).mean()
    fig = make_subplots(specs=[[{"secondary_y": True}]])
    fig.add_trace(go.Scatter(
        x=df_hops["Elapsed_s"], y=df_hops["ResponseTime_ms"],
        name="Válaszidő / kérés", mode="markers",
        marker=dict(color="#636efa", size=5, opacity=0.3),
    ), secondary_y=False)
    fig.add_trace(go.Scatter(
        x=df_hops["Elapsed_s"], y=df_hops["RollingResponseTime_ms"],
        name="Válaszidő · 20 kéréses gördülő átlag",
        line=dict(color="#636efa", width=3),
    ), secondary_y=False)
    fig.add_trace(go.Scatter(
        x=df_hops["Elapsed_s"], y=df_hops["HopCount"],
        name="Hop count / kérés", mode="markers",
        marker=dict(color="#00a878", size=5, opacity=0.3),
    ), secondary_y=True)
    fig.add_trace(go.Scatter(
        x=df_hops["Elapsed_s"], y=df_hops["RollingHopCount"],
        name="Hop count · 20 kéréses gördülő átlag",
        line=dict(color="#00a878", width=3),
    ), secondary_y=True)
    failures = df_hops[df_hops["Result"] != "ok"]
    if not failures.empty:
        fig.add_trace(go.Scatter(
            x=failures["Elapsed_s"], y=failures["ResponseTime_ms"],
            mode="markers", name="Sikertelen / timeout",
            marker=dict(color="red", symbol="x", size=12),
        ), secondary_y=False)
    fig.update_layout(
        title="Hop count és válaszidő · az első received eseménytől",
        plot_bgcolor="white", hovermode="x unified", height=400,
        margin=dict(t=65, b=55),
        xaxis_title="Eltelt idő az első received eseménytől (s)",
    )
    fig.update_yaxes(title_text="Válaszidő (ms)", secondary_y=False)
    fig.update_yaxes(title_text="Hop count", secondary_y=True, rangemode="tozero")
    return enable_time_navigation(fig)

def create_task_history(df_history):
    if df_history.empty:
        return None

    requests = sorted(df_history["Request"].unique())
    traces = []
    visibility = []
    for request in requests:
        rows = df_history[df_history["Request"] == request].sort_values("Time")
        labels = rows.apply(lambda row: f"{row['Event']} · {row['Node']}", axis=1)
        customdata = rows[["Event", "Node", "Target", "CurrentLoad", "QueueLength", "Sequence"]]
        traces.append(go.Scatter(
            x=rows["Time"],
            y=labels,
            mode="lines+markers+text",
            text=rows["Event"],
            textposition="middle right",
            line=dict(color="#64748b", width=2),
            marker=dict(
                size=11,
                color=[COLORS.get(event, "#64748b") for event in rows["Event"]],
                line=dict(color="white", width=1),
            ),
            customdata=customdata,
            hovertemplate=(
                "<b>%{customdata[0]}</b><br>"
                "Node: %{customdata[1]}<br>"
                "Cél: %{customdata[2]}<br>"
                "Terhelés: %{customdata[3]}<br>"
                "Queue: %{customdata[4]}<br>"
                "Idő: %{x|%H:%M:%S.%L}<br>"
                "Lépés: %{customdata[5]}<extra></extra>"
            ),
            visible=(request == requests[0]),
            name=request,
        ))
        visibility.append(request == requests[0])

    buttons = []
    for index, request in enumerate(requests):
        state = [False] * len(requests)
        state[index] = True
        buttons.append(dict(
            label=request,
            method="update",
            args=[{
                "visible": state,
            }, {
                "title": f"Task története · {request}",
                "yaxis.autorange": True,
            }],
        ))

    fig = go.Figure(data=traces)
    fig.update_layout(
        title=f"Task története · {requests[0]}",
        height=470,
        plot_bgcolor="white",
        hovermode="closest",
        margin=dict(l=190, r=35, t=105, b=85),
        xaxis=dict(title="Idő"),
        yaxis=dict(title="Esemény és node", autorange=True),
        updatemenus=[dict(
            type="dropdown",
            active=0,
            buttons=buttons,
            x=0,
            xanchor="left",
            y=-0.26,
            yanchor="top",
            bgcolor="#eff6ff",
            bordercolor="#93c5fd",
        )],
        annotations=[dict(
            text="Task kiválasztása:",
            x=0,
            y=-0.16,
            xref="paper",
            yref="paper",
            showarrow=False,
            xanchor="left",
        )],
    )
    return enable_time_navigation(fig)

def create_response_distribution(df_hops):
    if df_hops.empty:
        return None
    fig = go.Figure(go.Histogram(
        x=df_hops["ResponseTime_ms"],
        nbinsx=max(5, min(30, len(df_hops))),
        marker_color="#8b5cf6",
        hovertemplate="Válaszidő: %{x:.2f} ms<br>Kérések: %{y}<extra></extra>",
    ))
    fig.update_layout(
        title="Válaszidő-eloszlás",
        xaxis_title="Válaszidő (ms)",
        yaxis_title="Kérések száma",
        plot_bgcolor="white",
        height=360,
        margin=dict(t=65, b=55),
    )
    return fig

def create_error_chart(df_hops):
    elapsed = (
        df_hops["Elapsed_s"].dropna().clip(lower=0).astype(float)
        if {"Elapsed_s", "Result"} <= set(df_hops.columns)
        else pd.Series(dtype=float)
    )
    failures = (
        df_hops[df_hops["Result"] != "ok"]
        .dropna(subset=["Elapsed_s"])
        .sort_values("Elapsed_s")
        if not df_hops.empty and {"Elapsed_s", "Result"} <= set(df_hops.columns)
        else pd.DataFrame()
    )

    x_values = [0.0]
    y_values = [0]
    for elapsed_s in failures["Elapsed_s"] if not failures.empty else []:
        x_values.append(max(0.0, float(elapsed_s)))
        y_values.append(y_values[-1] + 1)

    if failures.empty and not elapsed.empty:
        x_values.append(float(elapsed.max()))
        y_values.append(0)

    fig = go.Figure(go.Scatter(
        x=x_values,
        y=y_values,
        mode="lines+markers",
        line=dict(color="#dc2626", width=3, shape="hv"),
        marker=dict(color="#dc2626", size=8),
        name="Hibák",
        hovertemplate="Eltelt idő: %{x:.2f} s<br>Kumulatív hibaszám: %{y}<extra></extra>",
    ))
    fig.update_layout(
        title=f"Hibák alakulása · {len(failures)} sikertelen kérés",
        xaxis_title="Eltelt idő az első received eseménytől (s)",
        yaxis_title="Kumulatív hibaszám",
        yaxis=dict(rangemode="tozero", dtick=1),
        plot_bgcolor="white",
        hovermode="x unified",
        height=380,
        margin=dict(t=65, b=55),
    )
    if failures.empty:
        fig.add_annotation(
            text="Nincs sikertelen kérés",
            x=0.5,
            y=0.95,
            xref="paper",
            yref="paper",
            showarrow=False,
        )
    return enable_time_navigation(fig)

def create_event_activity(df_history):
    if df_history.empty:
        return None
    activity = (
        df_history.groupby(["Node", "Event"], as_index=False)
        .size()
        .rename(columns={"size": "Count"})
    )
    fig = go.Figure()
    for event in sorted(activity["Event"].unique()):
        rows = activity[activity["Event"] == event]
        fig.add_trace(go.Bar(
            x=rows["Node"], y=rows["Count"], name=event,
            marker_color=COLORS.get(event, "#64748b"),
            hovertemplate="%{x}<br>" + event + ": %{y}<extra></extra>",
        ))
    fig.update_layout(
        title="Worker-aktivitás eseménytípusonként",
        barmode="stack",
        xaxis_title="Node",
        yaxis_title="Események száma",
        plot_bgcolor="white",
        height=360,
        margin=dict(t=65, b=80),
        legend=dict(orientation="h", y=-0.25),
    )
    return fig

def generate_full_dashboard(sim_info, plots, filename="comprehensive_network_dashboard_v2.html"):
    with open(filename, "w", encoding="utf-8") as f:
        f.write("<html><head><meta charset='utf-8'><title>Hálózati szimulációs riport</title>")
        f.write(
            "<style>"
            "body { margin: 0; font-family: Inter, ui-sans-serif, system-ui, sans-serif; "
            "background: #f1f5f9; color: #1e293b; }"
            ".page { max-width: 1500px; margin: 0 auto; padding: 28px; }"
            "h1 { margin: 0 0 8px; font-size: 30px; color: #0f172a; }"
            ".subtitle { margin: 0 0 24px; color: #64748b; }"
            ".summary, .chart-container { background: white; padding: 22px; border-radius: 14px; "
            "box-shadow: 0 4px 18px rgba(15,23,42,.06); margin-bottom: 22px; }"
            ".summary-heading { display: flex; justify-content: space-between; align-items: start; gap: 16px; }"
            ".summary h2 { margin: 0; font-size: 20px; } .summary p { margin: 7px 0 0; color: #64748b; }"
            ".badge { background: #dbeafe; color: #1d4ed8; padding: 7px 12px; border-radius: 999px; font-size: 13px; font-weight: 600; }"
            ".metric-grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(150px, 1fr)); gap: 12px; margin-top: 20px; }"
            ".metric-card { background: #f8fafc; border: 1px solid #e2e8f0; border-radius: 10px; padding: 14px; }"
            ".metric-card span { display: block; color: #64748b; font-size: 12px; margin-bottom: 6px; }"
            ".metric-card strong { font-size: 22px; color: #0f172a; } .metric-card.success strong { color: #15803d; }"
            ".metric-card.failure strong { color: #dc2626; }"
            ".chart-grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(420px, 1fr)); gap: 22px; }"
            ".chart-grid .chart-container { margin-bottom: 0; }"
            ".event-filters { display: flex; flex-wrap: wrap; gap: 12px; align-items: center; "
            "margin-bottom: 12px; padding: 12px 14px; background: #f8fafc; border: 1px solid #e2e8f0; border-radius: 10px; }"
            ".event-filters label { display: inline-flex; gap: 6px; align-items: center; font-size: 13px; font-weight: 600; }"
            ".event-filter-swatch { width: 10px; height: 10px; border-radius: 50%; display: inline-block; }"
            "@media (max-width: 700px) { .page { padding: 14px; } .chart-grid { grid-template-columns: 1fr; } }"
            "</style></head><body><main class='page'>"
        )
        f.write("<h1>Hálózati terheléselosztó riport</h1>")
        f.write("<p class='subtitle'>Interaktív áttekintés a taskok állapotáról, delegálásáról és teljesítményéről</p>")
        f.write(create_header_html(sim_info))
        first_chart = True
        utilization_pair_open = False
        for name, fig in plots.items():
            if not fig:
                continue
            if name == "worker_utilization":
                f.write("<div class='chart-grid'>")
                utilization_pair_open = True
            if name == "timeline":
                f.write(
                    "<div class='event-filters' data-timeline-filters>"
                    "<strong>Események:</strong>"
                    "<label><input type='checkbox' data-event='submit' checked>"
                    "<span class='event-filter-swatch' style='background:#8b5cf6'></span>submit</label>"
                    "<label><input type='checkbox' data-event='receive' checked>"
                    "<span class='event-filter-swatch' style='background:#2563eb'></span>receive</label>"
                    "<label><input type='checkbox' data-event='pass' checked>"
                    "<span class='event-filter-swatch' style='background:#f59e0b'></span>pass</label>"
                    "<label><input type='checkbox' data-event='queued' checked>"
                    "<span class='event-filter-swatch' style='background:#db2777'></span>queued</label>"
                    "<label><input type='checkbox' data-event='dequeued' checked>"
                    "<span class='event-filter-swatch' style='background:#be185d'></span>dequeued</label>"
                    "<label><input type='checkbox' data-event='started' checked>"
                    "<span class='event-filter-swatch' style='background:#0891b2'></span>started</label>"
                    "<label><input type='checkbox' data-event='finished' checked>"
                    "<span class='event-filter-swatch' style='background:#16a34a'></span>finished</label>"
                    "</div>"
                )
            wrapper = "chart-container"
            f.write(f"<div class='{wrapper}' data-chart-name='{name}'>")
            f.write(fig.to_html(
                full_html=False,
                include_plotlyjs="cdn" if first_chart else False,
                config={
                    "scrollZoom": name in {"timeline", "hops_response", "task_history"},
                    "displaylogo": False,
                    "responsive": True,
                    "modeBarButtonsToRemove": ["lasso2d", "select2d"],
                },
            ))
            f.write("</div>")
            first_chart = False
            if name == "overhead" and utilization_pair_open:
                f.write("</div>")
                utilization_pair_open = False
        if utilization_pair_open:
            f.write("</div>")
        f.write(
            "<script>(function () {"
            "const filters = document.querySelector('[data-timeline-filters]');"
            "const chart = document.querySelector('[data-chart-name=\"timeline\"] .plotly-graph-div');"
            "if (!filters || !chart) return;"
            "filters.querySelectorAll('input[data-event]').forEach(function (input) {"
            "input.addEventListener('change', function () {"
            "const event = input.dataset.event;"
            "const indices = chart.data.reduce(function (result, trace, index) {"
            "if (trace.meta && trace.meta.event_type === event) result.push(index); return result;"
            "}, []);"
            "Plotly.restyle(chart, {visible: input.checked}, indices);"
            "});"
            "});"
            "}());</script>"
        )
        f.write("</main></body></html>")
