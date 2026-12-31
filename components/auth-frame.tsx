import { Coin, Wordmark } from '@/components/brand';
import { Tilt } from '@/components/motion/tilt';

/** The pages outside the app: the company on the left, or on top on phones, and one task beside it. */
export function AuthFrame({ title, intro, children, foot }: { title: string; intro?: React.ReactNode; children: React.ReactNode; foot?: React.ReactNode }) {
  return (
    <div className="flex min-h-dvh flex-col lg:flex-row">
      <Tilt flat max={7} className="relative isolate flex shrink-0 items-center gap-4 overflow-hidden on-chrome px-5 py-5 lg:w-[44%] lg:flex-col lg:justify-center lg:gap-10 lg:px-10">
        <div
          aria-hidden="true"
          className="pointer-events-none absolute inset-0 -z-10 bg-cover bg-center opacity-45 mix-blend-screen"
          style={{ backgroundImage: "url('/brand/luxurycon-hero.webp')" }}
        />
        <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10 bg-[linear-gradient(135deg,transparent_20%,rgb(3_42_20/.25),transparent_78%)]" />
        <div className="perspective-[900px]"><div className="transform-3d motion-safe:animate-[emblem-in_1100ms_var(--ease-standard)_backwards]"><Coin thick className="w-16 lg:w-64" /></div></div>
        <div className="lg:text-center">
          <p className="leading-none"><Wordmark className="text-xl lg:text-4xl" /></p>
          <p className="mt-2 text-sm text-chrome-muted lg:mt-5 lg:text-base">Exceed yourself</p>
        </div>
      </Tilt>
      <main className="flex flex-1 flex-col px-4 py-8 lg:justify-center lg:px-12">
        <div className="mx-auto w-full max-w-md">
          <div className="card enter rounded-xl px-5 py-6 sm:px-8 sm:py-9">
            <h1 className="text-[1.625rem] lg:text-[2rem]">{title}</h1>
            {intro ? <p className="mt-2 text-sm text-muted">{intro}</p> : null}
            {children}
          </div>
          {foot ? <p className="mt-4 px-1 text-sm text-muted">{foot}</p> : null}
        </div>
      </main>
    </div>
  );
}
