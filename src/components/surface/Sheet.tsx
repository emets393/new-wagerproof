import { useRef, type ReactNode } from 'react';
import * as Dialog from '@radix-ui/react-dialog';
import * as Popover from '@radix-ui/react-popover';
import { Check } from 'lucide-react';
import { useIsMobile } from '@/hooks/use-mobile';
import './surface.css';

/**
 * The native half sheet on a phone and a centered dialog on a desktop. With `menu`
 * (sorting and filters) a desktop gets a dropdown under the button that opened it.
 */
export function Sheet({ open, onOpenChange, title, done = 'Done', menu = false, children }: {
  menu?: boolean; open: boolean; onOpenChange: (open: boolean) => void; title: string; done?: string; children: ReactNode;
}) {
  const isMobile = useIsMobile();
  const anchor = useRef<HTMLElement | null>(null);
  if (open && !anchor.current) anchor.current = document.activeElement as HTMLElement | null;
  if (!open) anchor.current = null;
  if (menu && !isMobile) {
    return (
      <Popover.Root open={open} onOpenChange={onOpenChange}>
        <Popover.Anchor virtualRef={anchor as React.RefObject<HTMLElement>} />
        <Popover.Portal>
          <Popover.Content align="end" sideOffset={10} collisionPadding={12} aria-label={title} className="wps-menu wps-dropdown">{children}</Popover.Content>
        </Popover.Portal>
      </Popover.Root>
    );
  }
  return (
    <Dialog.Root open={open} onOpenChange={onOpenChange}>
      <Dialog.Portal>
        <Dialog.Overlay className="wps-scrim" />
        <Dialog.Content className="wps-menu wps-sheet" aria-describedby={undefined}>
          <i className="wps-grabber" aria-hidden />
          <header>
            <Dialog.Title className="wps-h3">{title}</Dialog.Title>
            <Dialog.Close className="wps-link">{done}</Dialog.Close>
          </header>
          <div className="wps-sheet-body">{children}</div>
        </Dialog.Content>
      </Dialog.Portal>
    </Dialog.Root>
  );
}

/** A grouped list of choices with a green check on the current one. */
export function SheetChoices({ label, options, value, onChange, foot }: {
  label: string; options: Array<{ value: string; label: string }>; value: string; onChange: (value: string) => void; foot?: string;
}) {
  return (
    <section>
      <h3 className="wps-inset-head">{label}</h3>
      <div className="wps-inset" role="radiogroup" aria-label={label}>
        {options.map((option) => (
          <button key={option.value} type="button" role="radio" aria-checked={option.value === value} className="wps-option" onClick={() => onChange(option.value)}>
            {option.label}{option.value === value && <Check size={18} className="wps-green" aria-hidden />}
          </button>
        ))}
      </div>
      {foot && <p className="wps-foot">{foot}</p>}
    </section>
  );
}

/** Like SheetChoices, but any number can be on. */
export function SheetToggles({ label, options, values, onChange, foot }: {
  label: string; options: Array<{ value: string; label: string }>; values: string[]; onChange: (values: string[]) => void; foot?: string;
}) {
  return (
    <section>
      <h3 className="wps-inset-head">{label}</h3>
      <div className="wps-inset" role="group" aria-label={label}>
        {options.map((option) => {
          const on = values.includes(option.value);
          return (
            <button key={option.value} type="button" aria-pressed={on} className="wps-option" onClick={() => onChange(on ? values.filter((value) => value !== option.value) : [...values, option.value])}>
              {option.label}{on && <Check size={18} className="wps-green" aria-hidden />}
            </button>
          );
        })}
      </div>
      {foot && <p className="wps-foot">{foot}</p>}
    </section>
  );
}
