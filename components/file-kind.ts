const TYPES: Record<string, string> = { pdf: 'application/pdf', png: 'image/png', jpg: 'image/jpeg', jpeg: 'image/jpeg', webp: 'image/webp', gif: 'image/gif' };
/** The kind of a file, from its name when the record does not say. */
export const kindOf = (name: string) => TYPES[name.split('.').pop()?.toLowerCase() ?? ''] ?? null;
export const canPreview = (mime: string | null) => mime === 'application/pdf' || Boolean(mime?.startsWith('image/'));
