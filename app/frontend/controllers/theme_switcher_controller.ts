import { Controller } from '@hotwired/stimulus';
import * as Turbo from '@hotwired/turbo';
import { readTheme, updatePreferences } from '../utils/preferences_cookie';

export default class extends Controller {
  // Another tab can change the theme. A Turbo visit then brings a menu that
  // marks the new choice, while <html> still carries the old one.
  connect() {
    this.apply(readTheme());
  }

  select(
    event: Event & { params: { theme: string }; currentTarget: HTMLElement },
  ) {
    event.currentTarget.blur();

    const { theme } = event.params;
    updatePreferences({ theme });
    this.apply(theme);

    // The cached pages mark the previous choice in their menu.
    Turbo.cache.clear();
    Turbo.visit(window.location.href, { action: 'replace' });
  }

  // Turbo swaps head and body but leaves the attributes of <html> alone.
  // Without the attribute the stylesheet follows the system.
  private apply(theme?: string) {
    if (theme === 'light' || theme === 'dark') {
      document.documentElement.dataset.theme = `helios-${theme}`;
    } else {
      delete document.documentElement.dataset.theme;
    }
  }
}
