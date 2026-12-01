// Minimal Node typings so lint.sh can run `tsc --noEmit --strict` on the
// omp hook without a node_modules/@types/node install. Covers only what
// hooks/omp-state.ts and tests/test_omp_state_machine.ts use — extend it
// when they use more.

declare module "node:fs" {
  export function existsSync(path: string): boolean;
  export function mkdirSync(path: string, options?: { recursive?: boolean }): void;
  export function readFileSync(path: string, encoding: "utf8"): string;
  export function readdirSync(path: string): string[];
  export function renameSync(from: string, to: string): void;
  export function rmSync(path: string): void;
  export function writeFileSync(path: string, data: string): void;
}

declare module "node:path" {
  export function join(...parts: string[]): string;
}

declare const process: {
  pid: number;
  env: Record<string, string | undefined>;
  cwd(): string;
  kill(pid: number, signal?: number | string): boolean;
  exit(code?: number): never;
};
