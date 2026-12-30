import Link from 'next/link';
import { createClient } from '@/lib/supabase/server';

/** A record can be readable to someone who may not open its project. Then the project is named, not linked. */
export async function ProjectLink({ project }: { project: { id: string; ref: string | null; name: string } }) {
  const supabase = await createClient();
  const { data } = await supabase.from('projects').select('id').eq('id', project.id).maybeSingle();
  const text = `${project.ref ?? ''} ${project.name}`.trim();
  return data ? <Link className="font-semibold text-brand underline-offset-4 hover:underline" href={`/projects/${project.id}`}>{text}</Link> : <>{text}</>;
}
