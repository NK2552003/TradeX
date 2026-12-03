/**
 * Sanitizes an environment secret by trimming surrounding whitespace/newlines
 * and stripping matching wrapping quotes accidentally pasted into secret stores.
 */
export function cleanEnvSecret(raw: string | undefined | null): string | undefined {
  if (typeof raw !== 'string') return undefined;
  let value = raw.trim();
  if (
    value.length >= 2 &&
    ((value.startsWith('"') && value.endsWith('"')) ||
      (value.startsWith("'") && value.endsWith("'")))
  ) {
    value = value.slice(1, -1).trim();
  }
  return value.length > 0 ? value : undefined;
}

/**
 * Resolves configured OpenAI API keys in canonical AlphaJournal priority order:
 * 1. `OPEN_AI_KEY` (primary project secret)
 * 2. `OPENAI_API_KEY` (standard alias fallback if distinct)
 *
 * Empty, whitespace-only, and duplicate values are omitted so a stale or blank
 * alias never masks a working `OPEN_AI_KEY` (or vice versa on 401 retry).
 */
export function resolveOpenAiKeys(
  env: (name: string) => string | undefined,
): string[] {
  const keys: string[] = [];
  for (const name of ['OPEN_AI_KEY', 'OPENAI_API_KEY']) {
    const cleaned = cleanEnvSecret(env(name));
    if (cleaned && !keys.includes(cleaned)) {
      keys.push(cleaned);
    }
  }
  return keys;
}
