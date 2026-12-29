export function openBetslip(link: string, eventLink?: string | null): void {
  const target = link && !link.includes('{') ? link : eventLink && !eventLink.includes('{') ? eventLink : null;
  if (!target) return;
  window.open(target, '_blank', 'noopener,noreferrer');
}
