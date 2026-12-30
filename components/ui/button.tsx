import * as React from 'react';
import { Slot } from '@radix-ui/react-slot';
import { cva, type VariantProps } from 'class-variance-authority';
import { cn } from '@/lib/utils';

const buttonVariants = cva(
  'inline-flex min-h-11 items-center justify-center gap-2 rounded-sm px-4 text-sm font-semibold leading-tight transition-[background-color,border-color,color,box-shadow,translate,scale] duration-150 active:scale-[.98] disabled:cursor-not-allowed disabled:opacity-50 disabled:shadow-none [&_svg]:size-4 [&_svg]:shrink-0',
  {
    variants: {
      variant: {
        primary: 'bg-brand bg-linear-to-b from-white/14 to-transparent text-on-brand shadow-[inset_0_1px_0_rgb(255_255_255/.18),0_1px_2px_rgb(5_30_16/.3),0_6px_14px_-6px_rgb(5_30_16/.45)] enabled:hover:-translate-y-px hover:bg-brand-strong hover:shadow-[inset_0_1px_0_rgb(255_255_255/.18),0_2px_4px_rgb(5_30_16/.25),0_12px_22px_-8px_rgb(5_30_16/.55)]',
        secondary: 'border border-control/60 bg-paper text-ink shadow-[0_1px_2px_rgb(5_30_16/.06)] hover:border-control hover:bg-ground hover:shadow-[0_4px_10px_-4px_rgb(5_30_16/.2)]',
        quiet: 'text-brand underline-offset-4 hover:underline',
        danger: 'border border-danger/60 bg-paper text-danger shadow-[0_1px_2px_rgb(5_30_16/.06)] hover:border-danger hover:bg-danger-soft',
      },
      size: {
        md: '',
        sm: 'px-3',
        block: 'w-full',
      },
    },
    defaultVariants: { variant: 'primary', size: 'md' },
  },
);

export interface ButtonProps extends React.ButtonHTMLAttributes<HTMLButtonElement>, VariantProps<typeof buttonVariants> {
  asChild?: boolean;
}

export const Button = React.forwardRef<HTMLButtonElement, ButtonProps>(
  ({ className, variant, size, asChild = false, type, ...props }, ref) => {
    const Comp = asChild ? Slot : 'button';
    return <Comp ref={ref} type={asChild ? undefined : (type ?? 'button')} className={cn(buttonVariants({ variant, size }), className)} {...props} />;
  },
);
Button.displayName = 'Button';

export { buttonVariants };
