import { describe, it, expect, beforeEach, afterEach, vi } from 'bun:test';
import { confirmDialog, isConfirmDialogOpen } from '@/utils/confirm_dialog';

const query = (selector: string) =>
  document.querySelector(selector) as HTMLElement;

const dialog = () =>
  document.getElementById('turbo-confirm-dialog') as HTMLDialogElement;

// Mirrors the dialog in the application layout.
function createDOM() {
  document.body.innerHTML = `
    <dialog id="turbo-confirm-dialog">
      <i class="text-warning" data-confirm-icon-glyph></i>
      <p class="hidden" data-confirm-title></p>
      <p data-confirm-message></p>
      <button value="cancel" data-confirm-cancel>Cancel</button>
      <button class="btn btn-warning" value="confirm" data-confirm-accept>
        Confirm
      </button>
    </dialog>
  `;
}

// In a browser, Escape closes the dialog and leaves returnValue as it is. The
// close() of happy-dom empties it, which would hide an answer left over.
function pressEscape() {
  dialog().removeAttribute('open');
  dialog().dispatchEvent(new Event('close'));
}

describe('confirmDialog', () => {
  beforeEach(createDOM);

  afterEach(() => {
    vi.restoreAllMocks();
    document.body.innerHTML = '';
  });

  describe('the answer', () => {
    it('is yes after the confirm button', async () => {
      const answer = confirmDialog('Delete?');
      dialog().close('confirm');

      expect(await answer).toBe(true);
    });

    it('is no after the cancel button', async () => {
      const answer = confirmDialog('Delete?');
      dialog().close('cancel');

      expect(await answer).toBe(false);
    });

    it('is no after Escape, even when the last answer was yes', async () => {
      const first = confirmDialog('Delete?');
      dialog().close('confirm');
      await first;

      const second = confirmDialog('Delete?');
      pressEscape();

      expect(await second).toBe(false);
    });
  });

  it('tells whether it is open', async () => {
    expect(isConfirmDialogOpen()).toBe(false);

    const answer = confirmDialog('Delete?');
    expect(isConfirmDialogOpen()).toBe(true);

    dialog().close('cancel');
    await answer;
    expect(isConfirmDialogOpen()).toBe(false);
  });

  it('shows the given texts', () => {
    void confirmDialog('<strong>All</strong> data', {
      title: 'Delete?',
      button: 'Delete',
    });

    expect(query('[data-confirm-message] strong').textContent).toBe('All');
    expect(query('[data-confirm-title]').textContent).toBe('Delete?');
    expect(query('[data-confirm-title]').className).not.toContain('hidden');
    expect(query('[data-confirm-accept]').textContent).toBe('Delete');
  });

  it('takes nothing over from the question before', async () => {
    const first = confirmDialog('Delete?', {
      title: 'Backup',
      button: 'Delete',
      variant: 'error',
    });
    expect(query('[data-confirm-accept]').className).toContain('btn-error');
    expect(query('[data-confirm-icon-glyph]').className).toBe('text-error');
    dialog().close('cancel');
    await first;

    void confirmDialog('Stop?');

    const accept = query('[data-confirm-accept]');
    expect(accept.textContent).toBe('Confirm');
    expect(accept.className).toBe('btn btn-warning');
    expect(query('[data-confirm-icon-glyph]').className).toBe('text-warning');
    expect(query('[data-confirm-title]').className).toContain('hidden');
  });

  it('takes the focus off the submitter', async () => {
    document.body.insertAdjacentHTML('beforeend', '<button id="go"></button>');
    const submitter = query('#go');
    submitter.focus();

    const answer = confirmDialog('Delete?', { submitter });
    dialog().close('cancel');
    await answer;

    expect(document.activeElement).not.toBe(submitter);
  });

  it('asks through the browser when the layout has no dialog', async () => {
    document.body.innerHTML = '';
    const ask = vi.fn(() => true);
    vi.stubGlobal('confirm', ask);

    expect(await confirmDialog('Delete?')).toBe(true);
    expect(ask).toHaveBeenCalledWith('Delete?');

    vi.unstubAllGlobals();
  });
});
