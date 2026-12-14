export type Check = { cmd: string; ok: boolean; at: number }

declare module 'claude-code' {
  interface PluginState {
    proof: { lastEdit: number; lastCheck: Check }
  }
}
