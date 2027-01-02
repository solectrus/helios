import type { Model, ITheme } from 'survey-core';
import type { renderSurvey } from 'survey-js-ui';

// Lazily loads the SurveyJS runtime (survey-core + survey-js-ui, ~560 KB gzip)
// so it is only downloaded on pages that actually render a survey — not on
// every page via the eager Stimulus controller glob. The heavy imports live
// behind a dynamic import() that Rolldown splits into an async chunk,
// fetched the first time a survey controller connects.

export interface SurveyRuntime {
  Model: typeof Model;
  renderSurvey: typeof renderSurvey;
  buildTheme: () => ITheme;
}

// One-time init is memoised: a page may render several survey forms, but the
// runtime, localization patches and function registration must load once.
let runtimePromise: Promise<SurveyRuntime> | null = null;

export function loadSurveyRuntime(): Promise<SurveyRuntime> {
  return (runtimePromise ??= initRuntime());
}

async function initRuntime(): Promise<SurveyRuntime> {
  const {
    BorderlessDark,
    BorderlessLight,
    Model,
    renderSurvey,
    surveyLocalization,
  } = await import('./survey_runtime');

  // survey-core/i18n/german addresses the reader directly ("Bitte geben Sie
  // ein"). HELIOS phrases impersonally throughout, so the strings a user
  // actually meets (validation + commonly-rendered prompts) are patched to
  // match the rest of the UI.
  Object.assign(surveyLocalization.locales.de, {
    requiredError: 'Diese Frage muss beantwortet werden.',
    requiredErrorInPanel: 'Mindestens eine Frage muss beantwortet werden.',
    requiredInAllRowsError: 'Alle Fragen müssen beantwortet werden.',
    minSelectError: 'Mindestens {0} Antwort(en) sind erforderlich.',
    maxSelectError: 'Höchstens {0} Antwort(en) sind möglich.',
    minRowCountError: 'Mindestens {0} Zeilen brauchen eine Eingabe.',
    textMinLength: 'Mindestens {0} Zeichen sind erforderlich.',
    textMaxLength: 'Höchstens {0} Zeichen sind möglich.',
    textMinMaxLength: 'Zwischen {0} und {1} Zeichen sind erforderlich.',
    invalidEmail: 'Diese E-Mail-Adresse ist ungültig.',
    incompletePatternError:
      'Der Wert entspricht nicht dem erforderlichen Format.',
    commentText: 'Kommentar',
    ratingOptionsCaption: 'Zum Bewerten hier tippen…',
  });

  return {
    Model,
    renderSurvey,
    // Resolved per form, because the theme can change after the runtime loaded.
    buildTheme: () =>
      buildTheme(isDarkTheme() ? BorderlessDark : BorderlessLight),
  };
}

// Every HELIOS theme sets color-scheme, whether chosen or taken from the system.
function isDarkTheme(): boolean {
  return getComputedStyle(document.documentElement).colorScheme === 'dark';
}

// SurveyJS sets these as inline CSS variables on the root element, beating any
// stylesheet rule. Merged into the base theme in one applyTheme() call so vars
// we don't redefine (e.g. --sjs2-color-bg-basic-primary-disabled) keep their
// base-theme value.
//
// The v3 tokens form a graph: most component tokens derive from a handful of
// roots, so overriding a root (e.g. --sjs2-color-project-brand-600) carries
// through. BorderlessDark pins some of those derivations to literal colors,
// which is why a few tokens below look redundant but are not.
function buildTheme(base: ITheme): ITheme {
  // Fill of anything the user types or ticks into: text fields, and the empty
  // state of radios and checkboxes. A notch lighter than the question card so
  // an empty control still reads as a control.
  const inputFill = 'var(--helios-field)';

  // The light theme tints the question card, because its base-100 is as white
  // as the field. The dark one leaves the token unset and takes the card color.
  const questionFill = 'var(--helios-question, var(--color-base-100))';

  return {
    ...base,
    // survey-core 3.0.4 changed the default of `headerView` from "basic" to
    // "advanced". The advanced header renders title and description in a grid
    // of its own: capped at 540px and centred, so both sit far inside the edge
    // the questions below them start on. The basic header puts the two into
    // .sd-container-modern__title, where they take the inset of the page and
    // carry the gold rule that doubles as the progress bar (see survey.css).
    headerView: 'basic',
    cssVariables: {
      ...base.cssVariables,
      // Every component font family derives from this one.
      '--sjs2-typography-font-family-text': 'var(--font-sans)',

      // Borderless ships with base-unit 8px which inflates every padding
      // and gap. Drop to 6px so questions feel like form fields, not posters.
      '--sjs2-base-unit-size': '6px',
      '--sjs2-base-unit-spacing': '6px',
      '--sjs2-base-unit-radius': '0.625rem',

      // Gaps around and between the question cards. survey-core asks for 30px
      // each, which costs about 100px on a form of five questions. A 1280x800
      // laptop must show a whole page without scrolling, so both drop to 16px.
      '--sjs2-layout-component-page-box-gap-vertical': '1rem',
      '--sjs2-layout-component-survey-box-gap-vertical': '1rem',

      // Gap between a question title and its input.
      '--sjs2-layout-component-question-box-gap-vertical': '0.5rem',

      // survey-core insets the page content by another 30px on top of the
      // padding .sd-page already carries. Drop it, so the cards, the page
      // heading and the action bar all line up on one edge.
      '--sjs2-layout-component-page-content-area-padding-horizontal': '0',
      '--sjs2-layout-component-page-header-padding-horizontal': '0',

      // The two headings above a form grow to 28px and 22px by default. They
      // take the sizes the rest of the app gives a dialog title and an entry.
      '--sjs2-typography-font-size-component-survey-header-title': '1.125rem',
      '--sjs2-typography-line-height-component-survey-header-title': '1.75rem',
      '--sjs2-color-component-survey-header-default-title':
        'var(--color-base-content)',
      '--sjs2-typography-font-size-component-page-title': '1rem',
      '--sjs2-typography-line-height-component-page-title': '1.5rem',

      // Explanatory text supports what it belongs to rather than competing
      // with it, so all of it sits one step below the 16px body. survey-core
      // sizes it like the body and separates it by color alone.
      '--sjs2-typography-font-size-component-survey-header-description':
        '0.875rem',
      '--sjs2-typography-line-height-component-survey-header-description':
        '1.3125rem',
      '--sjs2-typography-font-size-component-page-description': '0.875rem',
      '--sjs2-typography-line-height-component-page-description': '1.3125rem',
      // The question step is the whole 14px tier: the prose blocks, the hint
      // under a choice label and the connection-test row read these two
      // values back out of the CSS instead of carrying sizes of their own.
      '--sjs2-typography-font-size-component-question-description': '0.875rem',
      '--sjs2-typography-line-height-component-question-description':
        '1.3125rem',

      // Survey root + body sit on the page color (base-200) so the area below
      // the gold ribbon reads as a single slab, same tone as the page
      // behind the modal. Only the question cards lift to base-100 (raised
      // tiles) and inputs go a step lighter on top of that.
      '--sjs2-color-utility-body': 'var(--color-base-200)',
      '--sjs2-color-utility-surface-survey': 'var(--color-base-200)',
      '--sjs2-color-utility-sheet': 'var(--color-base-200)',
      '--sjs2-color-bg-basic-primary': 'var(--color-base-200)',
      '--sjs2-color-bg-basic-tertiary': 'var(--color-base-200)',
      '--sjs2-color-bg-basic-secondary': 'var(--color-base-100)',
      '--sjs2-color-bg-basic-secondary-dim':
        'color-mix(in oklab, var(--color-base-100) 88%, var(--helios-contrast))',
      // Questions without a nested panel take the "simple" panel token, the
      // matrix and composite ones take the plain panel token. Both are cards.
      '--sjs2-color-component-panel-simple-default-bg': questionFill,
      '--sjs2-color-component-panel-default-bg': questionFill,
      '--sjs2-color-component-formbox-default-bg': inputFill,
      // The clear and open buttons inside a dropdown field.
      '--sjs2-color-component-action-neutral-tertiary-hovered-bg':
        'var(--helios-hover)',
      '--sjs2-color-component-radio-false-default-bg': inputFill,
      '--sjs2-color-component-checkbox-false-default-bg': inputFill,
      // A boolean question is a track with a sliding thumb. The track is a
      // field, so it takes the field fill, and the thumb rides on it in the
      // card color. Both default a step darker, which sinks the track into
      // the card and pushes the thumb below it.
      '--sjs2-color-component-boolean-default-bg': 'var(--helios-track)',
      '--sjs2-color-component-boolean-item-true-default-bg':
        'var(--color-base-100)',

      '--sjs2-color-fg-basic-primary':
        'color-mix(in oklab, var(--color-base-content) 92%, transparent)',

      // Descriptions and placeholders, in the muted tone of the rest of the UI.
      '--sjs2-color-fg-basic-secondary': 'var(--helios-muted)',

      '--sjs2-color-project-brand-600': 'var(--color-primary)',
      '--sjs2-color-bg-brand-primary-dim':
        'color-mix(in oklab, var(--color-primary) 88%, black)',
      '--sjs2-color-bg-brand-secondary':
        'color-mix(in oklab, var(--color-primary) 18%, transparent)',
      '--sjs2-color-fg-brand-on-primary': 'var(--color-primary-content)',

      '--sjs2-color-border-basic-secondary':
        'color-mix(in oklab, var(--color-base-content) 18%, transparent)',
      '--sjs2-color-border-basic-secondary-overlay':
        'color-mix(in oklab, var(--color-base-content) 20%, transparent)',
      '--sjs2-color-component-input-default-line':
        'color-mix(in oklab, var(--color-base-content) 26%, transparent)',

      '--sjs2-color-bg-alert-primary': 'var(--color-error)',
      '--sjs2-color-fg-alert-on-primary': 'var(--color-error-content)',
      '--sjs2-color-bg-positive-primary': 'var(--color-success)',
      '--sjs2-color-bg-note-primary': 'var(--color-info)',
      '--sjs2-color-bg-warning-primary': 'var(--color-warning)',

      // Surfaces are separated by tone, not by elevation.
      '--sjs2-border-effect-surface-default': '0 0 0 0 transparent',
      '--sjs2-border-effect-floating-default': '0 0 0 0 transparent',
    },
  };
}
