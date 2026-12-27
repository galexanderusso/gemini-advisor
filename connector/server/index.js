#!/usr/bin/env node
// The connector for Claude that consults Google's Gemini models as an advisor (display name in lib/config.js; internal
// name advisor). It reaches Google only through its signed helper (lib/helper.js), which holds the key.
// The order of the tool files below is the order of the tool list.
import './lib/quiet.js';
import { StdioServerTransport } from '@modelcontextprotocol/sdk/server/stdio.js';
import { VERSION, DISPLAY_NAME, DATA, log } from './core/setup.js';
import { server, shutdown, toolNames } from './core/server.js';
import { fresh } from './tools/cases.js';
import './tools/status.js';

process.stdin.on('end', shutdown);
process.stdin.on('close', shutdown);
process.on('SIGTERM', shutdown);
process.on('SIGINT', shutdown);
process.on('uncaughtException', (e) => { console.error('uncaught:', e); });
process.on('unhandledRejection', (e) => { console.error('unhandled:', e); });

// First the door to Claude, then the helper: should the helper not start, the tools are there and say so.
await server.connect(new StdioServerTransport());
let st = {}; try { st = await fresh(); } catch (e) { st = { state: 'not known', problem: e.message }; }
log('START', DATA, `connector ${VERSION}; ${toolNames.length} tools; settings ${st.state}${st.problem ? `: ${st.problem}` : ''}; mode ${st.mode || '?'}`);
console.error(`${DISPLAY_NAME} ${VERSION} started with ${toolNames.length} tools.`);
