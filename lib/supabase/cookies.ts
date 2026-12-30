/** Session cookies travel only over https where the platform itself does. */
export const cookieOptions = { path: '/', sameSite: 'lax' as const, secure: !(process.env.NEXT_PUBLIC_APP_URL ?? '').startsWith('http:') };
