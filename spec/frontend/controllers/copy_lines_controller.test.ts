import { afterEach, beforeEach, describe, expect, it, vi } from 'bun:test';
import { Application } from '@hotwired/stimulus';
import CopyLinesController from '@/controllers/copy_lines_controller';

describe('CopyLinesController', () => {
  let application: Application;
  const original = Object.getOwnPropertyDescriptor(navigator, 'clipboard');

  const button = () => document.querySelector('button')!;
  const settle = () => new Promise((resolve) => setTimeout(resolve, 0));

  function setClipboard(value: unknown) {
    Object.defineProperty(navigator, 'clipboard', {
      value,
      configurable: true,
    });
  }

  beforeEach(async () => {
    document.body.innerHTML = `
      <div data-controller="copy-lines">
        <button data-copy-lines-target="status" data-action="copy-lines#copy" data-state="idle">
          <span data-copy-lines-target="count"></span>
        </button>
        <pre data-copy-lines-target="source"><span>\n</span><span><time>01.01. 10:00:00</time> first</span><span>\n</span><span><time>01.01. 10:00:01</time> third</span></pre>
      </div>`;
    application = Application.start();
    application.register('copy-lines', CopyLinesController);
    await settle();
  });

  afterEach(() => {
    application.stop();
    document.body.innerHTML = '';
    if (original) Object.defineProperty(navigator, 'clipboard', original);
    else Reflect.deleteProperty(navigator, 'clipboard');
    Reflect.deleteProperty(document, 'execCommand');
  });

  const expected = '01.01. 10:00:00 first\n\n01.01. 10:00:01 third';

  it('copies one line per entry and reports how many', async () => {
    const writeText = vi.fn().mockResolvedValue(undefined);
    setClipboard({ writeText });

    button().click();
    await settle();

    expect(writeText).toHaveBeenCalledWith(expected);
    expect(button().dataset.state).toBe('copied');
    expect(button().textContent?.trim()).toBe('3');
  });

  // Without HTTPS the browser offers no navigator.clipboard.
  it('copies over plain HTTP as well', async () => {
    setClipboard(undefined);
    let copied: string | undefined;
    document.execCommand = vi.fn(() => {
      const textarea = document.querySelector<HTMLTextAreaElement>(
        '[data-controller] textarea',
      )!;
      copied = textarea.value.slice(
        textarea.selectionStart,
        textarea.selectionEnd,
      );
      return document.activeElement === textarea;
    });

    button().click();
    await settle();

    expect(copied).toBe(expected);
    expect(document.querySelector('textarea')).toBeNull();
    expect(button().dataset.state).toBe('copied');
  });

  // When the logs cannot be read, the error message stands there as plain text.
  it('copies a message that is not split into elements', async () => {
    const writeText = vi.fn().mockResolvedValue(undefined);
    setClipboard({ writeText });
    document.querySelector('pre')!.textContent = 'first\nsecond\n';

    button().click();
    await settle();

    expect(writeText).toHaveBeenCalledWith('first\nsecond');
    expect(button().textContent?.trim()).toBe('2');
  });

  // A file is one element, which the highlighter fills with colored parts.
  it('copies a highlighted file as it is', async () => {
    const writeText = vi.fn().mockResolvedValue(undefined);
    setClipboard({ writeText });
    document.querySelector('pre')!.innerHTML =
      '<code><span>services:</span>\n  <span>web:</span> <span>a</span>\n</code>';

    button().click();
    await settle();

    expect(writeText).toHaveBeenCalledWith('services:\n  web: a');
    expect(button().textContent?.trim()).toBe('2');
  });

  it('leaves the clipboard alone when there is nothing to copy', async () => {
    const writeText = vi.fn().mockResolvedValue(undefined);
    setClipboard({ writeText });
    document.querySelector('pre')!.replaceChildren();

    button().click();
    await settle();

    expect(writeText).not.toHaveBeenCalled();
    expect(button().dataset.state).toBe('failed');
  });

  it('reports a refused copy', async () => {
    const error = vi.spyOn(console, 'error').mockImplementation(() => {});
    setClipboard({ writeText: vi.fn().mockRejectedValue(new Error('denied')) });

    button().click();
    await settle();

    expect(button().dataset.state).toBe('failed');
    error.mockRestore();
  });
});
