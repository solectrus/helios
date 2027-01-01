import { Controller } from '@hotwired/stimulus';
import { copyText } from '../utils/copy_text';

// Copies every line of the source. Each log line is an element of its own, an
// error message is one plain text that can span several lines. The markup shows
// the result, it reacts to data-state.
export default class CopyLinesController extends Controller<HTMLElement> {
  static readonly targets = ['source', 'status', 'count'];

  declare readonly sourceTarget: HTMLElement;
  declare readonly statusTarget: HTMLElement;
  declare readonly countTarget: HTMLElement;

  private static readonly FEEDBACK_MS = 2500;

  private timer?: number;

  disconnect() {
    clearTimeout(this.timer);
  }

  async copy() {
    // An empty line carries a line break to keep its height.
    const lines = Array.from(this.sourceTarget.childNodes).flatMap((node) =>
      (node.textContent ?? '').replace(/\n$/, '').split('\n'),
    );
    while (lines[0] === '') lines.shift();

    // Nothing to copy, so the clipboard keeps what it holds.
    if (lines.length === 0) {
      this.report('failed');
      return;
    }

    try {
      await copyText(lines.join('\n'), this.element);
      this.countTarget.textContent = String(lines.length);
      this.report('copied');
    } catch (error) {
      console.error('Failed to copy:', error);
      this.report('failed');
    }
  }

  private report(state: 'copied' | 'failed') {
    this.statusTarget.dataset.state = state;
    clearTimeout(this.timer);
    this.timer = window.setTimeout(() => {
      this.statusTarget.dataset.state = 'idle';
    }, CopyLinesController.FEEDBACK_MS);
  }
}
