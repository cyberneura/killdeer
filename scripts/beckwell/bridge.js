import { createClaudeProtocol } from '../../vendor/beckwell-ai-chat/src/claude.ts';
import { createCodexProtocol } from '../../vendor/beckwell-ai-chat/src/codex.ts';
import { createAcpProtocol } from '../../vendor/beckwell-ai-chat/src/acp.ts';

const items = [];
let protocol, agentKind, ready = false, busy = false, session = null;
let usage = null, failed = false;
const host = {
  items,
  push(item) {
    items.push(item);
    if (item.kind === 'permission' && !item.decision) {
      // ACP may offer only a permanent rejection. Cancel this request
      // without persisting a permission choice in the user's agent.
      item.decision = agentKind === 'opencode' ? 'cancelled' : 'deny';
      void protocol.respondPermission(item, item.decision);
    }
    if (item.kind === 'question' && !item.decision) {
      item.decision = 'declined';
      void protocol.answerQuestion?.(item, null);
    }
    chatChanged();
  },
  note(text, level = 'info') {
    if (!ready && level === 'error') failed = true;
    host.push({ kind: 'note', text, level });
  },
  write: async payload => {
    const ok = await new Promise(resolve => writeAgentLine(JSON.stringify(payload), resolve));
    if (!ok) host.note('The agent connection closed.', 'error');
    return ok;
  },
  scrollToBottom: () => chatChanged(),
  setBusy(value) { busy = value; chatChanged(); },
  setReady(value) { ready = value; chatChanged(); },
  setSession(value) { session = value; chatChanged(); },
  setUsage(value) { usage = value; chatChanged(); },
  setWorkingDirectory() {},
  setCommands() {},
  setModels() {},
  clear() { items.length = 0; chatChanged(); },
  restart(note) { host.note(note); endAgentSession(); },
  interruptFailed(note) { host.note(note, 'error'); },
};

globalThis.startChat = (agent, cwd, model, instructions) => {
  agentKind = agent;
  const options = { resume: null, model: model || null, readClaudeSessions: async () => '' };
  if (agent === 'claude') {
    protocol = createClaudeProtocol(host, options);
  } else if (agent === 'codex') {
    protocol = createCodexProtocol(host, {
      ...options, requireNoMcpTools: true,
      clientInfo: { name: 'killdeer', title: 'Killdeer', version: '1' },
      threadParams: {
        cwd, approvalPolicy: 'never', sandbox: 'read-only', ephemeral: true,
        developerInstructions: instructions,
        ...(model ? { model } : {}),
      },
    });
  } else {
    protocol = createAcpProtocol(host, options, { agentName: 'OpenCode' });
  }
  protocol.start({ cwd });
};

globalThis.receiveAgentLine = line => {
  let event;
  try { event = JSON.parse(line); } catch { return; }
  protocol.handleMessage(event);
  chatChanged();
};

globalThis.sendChat = (display, prompt) => {
  host.push({ kind: 'user', text: display });
  host.setBusy(true);
  return protocol.send(prompt);
};
globalThis.interruptChat = () => protocol.interrupt().then(sent => {
  if (!sent) host.note('The agent could not stop the response.', 'error');
});
globalThis.readChat = () => JSON.stringify({
  ready, busy, failed, model: session?.model || '', usage,
  messages: items.flatMap((item, id) => {
    switch (item.kind) {
      case 'user':
      case 'text':
      case 'note':
      case 'thinking':
        return item.text ? [{ id, kind: item.kind, text: item.text }] : [];
      case 'tool_use':
        return [{ id, kind: 'activity', text: item.name }];
      case 'permission':
        return [{ id, kind: 'activity', text: `Permission ${item.decision === 'cancelled' ? 'cancelled' : 'denied'} · ${item.toolName}` }];
      default:
        return [];
    }
  }),
});
