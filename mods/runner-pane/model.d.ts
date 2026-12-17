import type { Agent, Owner } from './types'

export function duration(seconds: number): string
export function cleanTitle(raw: string, project: string): string
export function labelOf(run: { ref: string; repo: string; project: string }): string
export function ownerOf(
  run: { pid: number | null; repo: string; session: { id: string } | null },
  agents: Agent[],
  parents: Map<number, number>,
): Owner | null
export function groupRuns<R extends { project: string; kind: string; old: boolean }>(
  runs: R[],
  project: string,
): { here: R[]; others: [string, R[]][]; broken: R[]; old: R[] }
export function quote(value: string): string
export function attachCommand(agent: { id: string; configDir: string }): string
