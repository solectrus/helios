import { Controller } from '@hotwired/stimulus';

export default class extends Controller {
  static values = { delay: Number };
  declare delayValue: number;
  declare hasDelayValue: boolean;

  private timeoutId?: number;

  connect() {
    if (!this.hasDelayValue) return;

    this.timeoutId = window.setTimeout(() => this.dismiss(), this.delayValue);
  }

  disconnect() {
    if (this.timeoutId !== undefined) window.clearTimeout(this.timeoutId);
  }

  dismiss() {
    this.element.addEventListener(
      'transitionend',
      () => this.element.remove(),
      {
        once: true,
      },
    );
    this.element.classList.add('transition', 'duration-500', 'opacity-0');
  }
}
