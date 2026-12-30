/**
 * Defaults por provider — fonte única de verdade.
 * Usados apenas como fallback quando o banco retorna null
 * (ex: org recém-criada antes do primeiro save).
 */
export const AI_DEFAULT_MODELS = {
  google: 'gemini-3.5-flash-lite',
} as const;

export const AI_DEFAULT_PROVIDER = 'google' as const;
