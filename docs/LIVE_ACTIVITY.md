# Dynamic Island / Live Activities

## Behavior

| Agent state on VPS | Dynamic Island |
|--------------------|----------------|
| `running` | Shows elapsed time in **minutes** (`Nm` / expanded `N min`) |
| `completed` | Green **checkmark** |
| `failed` | Error icon |

## Why closing the app does not stop work

All agent loops (`agent_runs`) execute inside the FastAPI process on the Ubuntu VPS (`systemd` unit `mobile-cursor`).  
The iPhone only streams progress over WebSocket and mirrors status into `ActivityKit`.

- App backgrounded → `BGAppRefresh` + short `beginBackgroundTask` to refresh Live Activity / reconnect WS  
- App force-quit → VPS keeps running; next launch calls `/api/runs/active` and rehydrates the Island  

## Implementation

- Attributes: `AgentActivityAttributes` (shared with widget extension)  
- Manager: `AgentLiveActivityManager`  
- Widget UI: `AgentLiveActivityWidget` (compact / minimal / expanded)  
- Events: `run_started`, `run_progress`, `run_finished` over `/ws`  
