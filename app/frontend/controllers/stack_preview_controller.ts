import { Controller } from '@hotwired/stimulus';

export default class extends Controller {
  static targets = ['code'];

  declare codeTargets: HTMLElement[];

  async connect() {
    // highlight.js core + languages load only when a stack preview is actually
    // rendered (the /services/files/show page), not on every page via the eager
    // controller glob. Dynamic imports split them into an async chunk. The
    // colors are in styles/code.css.
    const [{ default: hljs }, { default: yaml }, { default: properties }] =
      await Promise.all([
        import('highlight.js/lib/core'),
        import('highlight.js/lib/languages/yaml'),
        import('highlight.js/lib/languages/properties'),
      ]);
    if (!this.element.isConnected) return;

    // Idempotent across reconnects — registering an already-known language
    // just overwrites the same definition.
    hljs.registerLanguage('yaml', yaml);
    hljs.registerLanguage('properties', properties);

    this.codeTargets.forEach((code) => {
      hljs.highlightElement(code);
    });
  }
}
