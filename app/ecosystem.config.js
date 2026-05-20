module.exports = {
  apps: [
    {
      name: "bot-panel",
      script: "run.py",
      cwd: "/opt/bot-panel/app",
      interpreter: "/opt/bot-panel/.venv/bin/python3",
      instances: 1,
      autorestart: true,
      watch: false,
      max_memory_restart: "1G",
      error_file: "logs/pm2-error.log",
      out_file: "logs/pm2-out.log",
      merge_logs: true,
      log_date_format: "YYYY-MM-DD HH:mm:ss",
      env: {
        PYTHONUNBUFFERED: "1",
        PANEL_PORT: "2356",
        PANEL_BIND: "0.0.0.0"
      }
    }
  ]
};
