import { Application } from '@hotwired/stimulus';
import { registerControllers } from 'stimulus-vite-helpers';
import type { TurboFrameMissingEvent } from '@hotwired/turbo';
import * as Turbo from '@hotwired/turbo';
import { confirmDialog } from './confirm_dialog';

// Start Stimulus application
export const application = Application.start();

// Configure Stimulus development experience
application.debug = false; // process.env.NODE_ENV === 'development';

// Register both the global frontend controllers and the ViewComponent
// sidecar controllers. Vite resolves both globs at build time into a single
// module map.
registerControllers(
  application,
  import.meta.glob(
    [
      '../controllers/*_controller.{js,ts}',
      '../../components/**/*_controller.{js,ts}',
    ],
    { eager: true },
  ),
);

// Error handling for missing Turbo frames
document.addEventListener('turbo:frame-missing', (event) => {
  const {
    detail: { response },
  } = event as TurboFrameMissingEvent;
  event.preventDefault();
  window.location.href = response.url;
});

Turbo.StreamActions.redirect = function (this: Element) {
  const target = this.getAttribute('target');
  if (target) {
    Turbo.visit(target);
  }
};

declare module '@hotwired/turbo' {
  const config: {
    drive: {
      progressBarDelay: number;
    };
    forms: {
      confirm: (
        message: string,
        form: HTMLFormElement,
        submitter?: HTMLElement,
      ) => Promise<boolean>;
    };
  };
}

// Turbo waits 500 ms before it shows the progress bar, which is tuned for
// hosts that answer most navigations within that window. HELIOS runs on
// Raspberry Pi class hardware where a page can take a second or more, so the
// default turns the first half second into a dead moment. 100 ms is late
// enough that a fast navigation still completes without any bar appearing.
Turbo.config.drive.progressBarDelay = 100;

// Replace browser confirm() with confirmDialog. Title, button and colour come
// from data-turbo-confirm-* on the submitter or the form.
Turbo.config.forms.confirm = (
  message: string,
  form: HTMLFormElement,
  submitter?: HTMLElement,
) => {
  const read = (key: string) => submitter?.dataset[key] || form.dataset[key];
  return confirmDialog(message, {
    title: read('turboConfirmTitle'),
    button: read('turboConfirmButton'),
    variant: read('turboConfirmVariant'),
    submitter,
  });
};
