// Browsers offer navigator.clipboard over HTTPS and on localhost only. HELIOS
// often runs over plain HTTP in the home network, where a hidden textarea and
// the older command are the only way.
//
// `host` takes the textarea. Inside an open dialog it has to be a part of that
// dialog, because everything outside is inert and cannot be selected.
export async function copyText(text: string, host: HTMLElement): Promise<void> {
  if (navigator.clipboard) {
    await navigator.clipboard.writeText(text);
    return;
  }

  const focused = document.activeElement as HTMLElement | null;
  const textarea = document.createElement('textarea');
  textarea.value = text;
  textarea.readOnly = true;
  textarea.style.position = 'fixed';
  textarea.style.opacity = '0';
  host.append(textarea);
  // select() only moves the cursor to the end on iOS.
  textarea.focus({ preventScroll: true });
  textarea.setSelectionRange(0, text.length);

  try {
    if (!document.execCommand('copy')) throw new Error('Copy was refused');
  } finally {
    textarea.remove();
    focused?.focus({ preventScroll: true });
  }
}
