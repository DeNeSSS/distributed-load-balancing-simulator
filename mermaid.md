``` mermaid
flowchart TD
    subgraph GenServerPart [Generator GenServer]
        direction TD
        ReqIn[Kérésgenerálás hívása: generate_traffic*] --> BuildTasks[Payloadok előállítása és egyedi request_id kiosztása]
        BuildTasks --> HasTasks{Van kiküldendő task és cél-node?}
        HasTasks -->|Nem| EmptyReply[Üres lista visszaadása]
        HasTasks -->|Igen| RecordReq[Taskok rögzítése a requests mapben és sorba állítás]

        ResultIn["Eredmény érkezése: handle_cast :task_result"] --> UpdateReq[Task eredményének és end_time-jának frissítése]
        UpdateReq --> WaitState[Várakozás további eredményekre vagy kérésekre]

        TaskDoneMsg["Üzenet a tasktól: :dispatch_complete"] --> ReplyCaller[Válasz küldése a hívónak és select_state mentése]
        ReplyCaller --> WaitState
    end

    subgraph DispatchTaskPart [Dispatch Task külön folyamat]
        direction LR
        StartTask[Dispatch task indítása spawn_monitorral] --> LoopStart[Következő task kiválasztása a csomagból]
        LoopStart --> DelayStep[Késleltetés kiszámítása és jitterrel való várakozás]
        DelayStep --> PickNode[Cél-node kiválasztása node_select_fun segítségével]
        PickNode --> SubmitReq[ServerNode.submit hívása a cél-node-ra]
        SubmitReq --> MoreInBatch{Van még task a csomagban?}
        MoreInBatch -->|Igen| LoopStart
        MoreInBatch -->|Nem| NotifyDone[Befejezés jelzése a GenServernek: :dispatch_complete]
    end

    RecordReq --> StartTask
    NotifyDone --> TaskDoneMsg
```