import { formDefinitions, toWord } from '@/lib/forms/definitions';
import { wordFile } from '@/lib/forms/word';

export const dynamic = 'force-dynamic';

/** Blank forms as a Word file: one form (`id`) or every form of a group (`group`), one page each. */
export async function GET(request: Request) {
  const at = new URL(request.url).searchParams, id = at.get('id'), group = at.get('group')?.slice(0, 80);
  const none = () => new Response('This form does not exist. Go back and choose another one.', { status: 404, headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' } });
  if (id ? !/^[A-Z]{1,2}\d{2}$/.test(id) : !group) return none();
  const forms = await formDefinitions(id ? { id } : { group });
  if (!forms.length) return none();
  const title = id ? `${id} ${forms[0].title}` : `Forms ${group}`;
  return new Response(wordFile(forms.map(toWord), title), {
    headers: {
      'Content-Type': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      'Content-Disposition': `attachment; filename="${title.replace(/[^\w -]/g, '').replace(/\s+/g, '-')}.docx"`, 'Cache-Control': 'private, no-store', 'X-Content-Type-Options': 'nosniff',
    },
  });
}
