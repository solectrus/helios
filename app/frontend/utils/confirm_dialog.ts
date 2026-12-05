// The daisyUI modal that replaces the browser confirm(). The dialog element
// lives in the layout with this id. Its buttons use value="confirm" /
// value="cancel" inside method="dialog" forms, so dialog.returnValue reflects
// the choice.
const DIALOG_ID = 'turbo-confirm-dialog';

type ConfirmOptions = {
  title?: string;
  button?: string;
  // 'error' for a confirm that loses data, anything else reverses a decision.
  variant?: string;
  // Gets the focus back from the browser on close, and loses it again here.
  submitter?: HTMLElement;
};

const findDialog = () =>
  document.getElementById(DIALOG_ID) as HTMLDialogElement | null;

export function isConfirmDialogOpen(): boolean {
  return findDialog()?.open ?? false;
}

export function confirmDialog(
  message: string,
  { title, button, variant, submitter }: ConfirmOptions = {},
): Promise<boolean> {
  const dialog = findDialog();
  if (!dialog) return Promise.resolve(confirm(message));

  // innerHTML: all confirm messages come from trusted i18n yamls and may
  // include light formatting (<br>, <strong>). Interpolated values come
  // from server-side helpers (l(), service names from compose), not user
  // input.
  const messageEl = dialog.querySelector('[data-confirm-message]');
  if (messageEl) messageEl.innerHTML = message;

  // Optional bold title above the message. Hidden again when not supplied,
  // so confirms without a title keep the plain single-paragraph layout.
  const titleEl = dialog.querySelector('[data-confirm-title]');
  if (titleEl) {
    titleEl.textContent = title ?? '';
    titleEl.classList.toggle('hidden', !title);
  }

  const acceptButton = dialog.querySelector<HTMLButtonElement>(
    '[data-confirm-accept]',
  );
  if (acceptButton) {
    acceptButton.classList.toggle('btn-error', variant === 'error');
    acceptButton.classList.toggle('btn-warning', variant !== 'error');
    // Capture default label on first call so we can restore it when no
    // override is supplied. textContent is trimmed because the layout
    // indents the button content for readability.
    acceptButton.dataset.confirmDefault ??=
      acceptButton.textContent?.trim() ?? '';
    acceptButton.textContent = button || acceptButton.dataset.confirmDefault;
  }

  const icon = dialog.querySelector('[data-confirm-icon-glyph]');
  icon?.classList.toggle('text-error', variant === 'error');
  icon?.classList.toggle('text-warning', variant !== 'error');

  return new Promise<boolean>((resolve) => {
    dialog.addEventListener(
      'close',
      () => {
        // Browser restores focus to the submitter on close. If the submitter
        // lives inside a CSS focus-driven container (e.g. daisyUI dropdown),
        // the container would re-open. Drop the focus so any such container
        // collapses.
        submitter?.blur();
        resolve(dialog.returnValue === 'confirm');
      },
      { once: true },
    );
    // Reset returnValue: it persists across opens, and ESC / backdrop submitters
    // without an explicit value don't overwrite it. Without this, a previous
    // 'confirm' would leak into the next interaction and be treated as accepted.
    dialog.returnValue = '';
    dialog.showModal();
  });
}
