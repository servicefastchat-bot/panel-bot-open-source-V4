import os
import sys
from pathlib import Path

# Ensure the app folder is in the system path
current_dir = Path(__file__).parent.resolve()
if str(current_dir) not in sys.path:
    sys.path.insert(0, str(current_dir))

from bot_panel.app import create_app, create_socketio

if __name__ == "__main__":
    app = create_app()
    socketio = create_socketio(app)
    
    port = int(os.getenv("PANEL_PORT", "2356"))
    host = os.getenv("PANEL_BIND", "0.0.0.0")
    
    print(f"Starting Bot Panel on {host}:{port}...", flush=True)
    socketio.run(app, host=host, port=port)
