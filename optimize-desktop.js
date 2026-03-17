import { spawn } from 'child_process';
import { createInterface } from 'readline';

const server = spawn('node', ['dist/index.js'], {
  stdio: ['pipe', 'pipe', 'inherit']
});

const rl = createInterface({ input: server.stdout });

// Helper to send request
let idCounter = 1;
function sendRequest(method, params = {}) {
  const request = {
    jsonrpc: '2.0',
    id: idCounter++,
    method: 'tools/call',
    params: {
      name: method,
      arguments: params
    }
  };
  console.log(`\n[MCP] Calling tool: ${method}...`);
  server.stdin.write(JSON.stringify(request) + '\n');
}

// State machine
let state = 'INIT';

rl.on('line', (line) => {
  try {
    const response = JSON.parse(line);
    
    if (state === 'INIT') {
      // Step 1: Set Layout to BSP
      state = 'SET_BSP';
      sendRequest('yabai_set_layout', { layout: 'bsp' });
      
    } else if (state === 'SET_BSP') {
      // Step 2: Query Windows to verify
      console.log('✅ Layout set to BSP.');
      console.log(JSON.stringify(response.result.content[0].text, null, 2));
      
      state = 'QUERY_WINDOWS';
      sendRequest('yabai_query_windows', { space: 0 }); // 0 usually implies current space in some contexts, or we might need to query spaces first. 
      // Actually yabai query --windows --space returns windows for current space if no space arg, but let's see. 
      // The schema says space is optional.
      
    } else if (state === 'QUERY_WINDOWS') {
      console.log('✅ Windows Queried.');
      const windows = JSON.parse(response.result.content[0].text);
      console.log(`Found ${windows.length} windows on current space.`);
      
      // Step 3: Focus the first window (just to show interaction)
      if (windows.length > 0) {
        state = 'FOCUS_WINDOW';
        const targetRequest = {
            jsonrpc: '2.0',
            id: idCounter++,
            method: 'tools/call',
            params: {
                name: 'yabai_focus_window',
                arguments: { window_id: windows[0].id }
            }
        };
        console.log(`\n[MCP] Focusing window ${windows[0].id} (${windows[0].app})...`);
        server.stdin.write(JSON.stringify(targetRequest) + '\n');
      } else {
         console.log('No windows to focus. Exiting.');
         server.kill();
         process.exit(0);
      }
      
    } else if (state === 'FOCUS_WINDOW') {
        console.log('✅ Window Focused.');
        console.log(JSON.stringify(response.result.content[0].text, null, 2));
        console.log('\n✨ Optimization Complete.');
        server.kill();
        process.exit(0);
    }
    
  } catch (e) {
    // console.log('Raw:', line);
  }
});

// Start by listing tools to "warm up" or just waiting a tick? 
// Actually we can just start sending requests if the server is ready.
// But we need to trigger the loop.
// We'll send a list tools request just to verify connection first.
// Oh wait, my logic above expects the first response to trigger SET_BSP. 
// So let's send a dummy list_tools first.

const initRequest = {
  jsonrpc: '2.0',
  id: idCounter++,
  method: 'tools/list',
  params: {}
};
server.stdin.write(JSON.stringify(initRequest) + '\n');
