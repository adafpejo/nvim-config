local M =  {}

M.ai_command_timeout = 20000
M.glabui_summary_cmd = {
  "omp",
  "-p",
  "--no-session",
  "--no-tools",
  "--model",
  "anthropic/claude-haiku-4-5",
  "You are a text rewriting assistant. Follow the instruction exactly. Output ONLY the rewritten text — no explanations, no markdown, no extra text. Rewrite the diff above as the merge request summary. If paths are marked omitted, mention them in one line and summarize only the shown diff.",
}
M.glabui_summary_timeout = 120000
M.glabui_summary_chars = 180000

return M
