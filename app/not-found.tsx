import Link from 'next/link';
import { AuthFrame } from '@/components/auth-frame';

export default function NotFound() {
  return (
    <AuthFrame title="Not available" intro="This page does not exist, or the record is not available to you.">
      <p className="mt-6"><Link href="/" className="tap inline-flex items-center font-semibold text-brand underline-offset-4 hover:underline">Go to Home</Link></p>
    </AuthFrame>
  );
}
