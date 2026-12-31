'use server';

import {
  openFile as openCoreFile,
  runCommand as runCoreCommand,
  viewFile as viewCoreFile,
} from '@/lib/core/commands';
import type { CommandResult } from '@/lib/core/commands';

// Compatibility facade while specialized screens move to the explicit core boundary.
export type { CommandResult };
export async function runCommand(operation: string, payload: Record<string, unknown>, commandId: string): Promise<CommandResult> {
  return runCoreCommand(operation, payload, commandId);
}
export async function viewFile(fileId: string): ReturnType<typeof viewCoreFile> {
  return viewCoreFile(fileId);
}
export async function openFile(fileId: string): ReturnType<typeof openCoreFile> {
  return openCoreFile(fileId);
}
