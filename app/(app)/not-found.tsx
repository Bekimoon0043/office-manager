import Link from 'next/link';

/** Keeps the menu on screen when a record is missing or not open to this person. */
export default function NotFound() {
  return (
    <div className="py-6">
      <h1 className="text-2xl">Not available</h1>
      <p className="mt-3 text-muted">This record does not exist, or it is not available to you.</p>
      <p className="mt-6"><Link href="/" className="tap inline-flex items-center font-semibold text-brand underline-offset-4 hover:underline">Go to Home</Link></p>
    </div>
  );
}
