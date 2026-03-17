import { spawn } from "child_process";
import { createInterface } from "readline";

const server = spawn("node", ["dist/index.js"], {
  stdio: ["pipe", "pipe", "inherit"],
});

const rl = createInterface({ input: server.stdout });

// Send a request to list tools
const request = {
  jsonrpc: "2.0",
  id: 1,
  method: "tools/list",
  params: {},
};

console.log("Sending request to MCP server...");
server.stdin.write(JSON.stringify(request) + "\n");

rl.on("line", (line) => {
  try {
    const response = JSON.parse(line);
    console.log("Received response:", JSON.stringify(response, null, 2));
    server.kill();
    process.exit(0);
  } catch (e) {
    console.log("Received non-JSON line:", line);
  }
});

// Handle errors
server.on("error", (err) => {
  console.error("Failed to start server:", err);
});
