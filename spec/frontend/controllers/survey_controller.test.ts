import { describe, it, expect, beforeEach, afterEach, vi } from 'bun:test';
import { Application } from '@hotwired/stimulus';
import SurveyController from '@/controllers/survey_controller';

const SURVEY_URL = '/survey.json';
const TEST_URL = '/connection_test';
const CHECK_URL = '/write_check';

const TEST_BUTTON = `
  <div class="connection-test">
    <button type="button" data-test-target="shelly" data-test-check="reachability"
            data-test-fields="shelly_host:host,password">Test</button>
    <span class="connection-test__status"></span>
  </div>`;

const text = (name: string) => ({ type: 'text', name });

type Answer = Record<string, unknown> | Error;

// Renders the real SurveyJS form, so the specs also notice when an update of
// the library changes the events the controller relies on.
describe('SurveyController', () => {
  let app: Application;
  let submitted: string[];
  let answers: Record<string, Answer>;
  let fetchMock: ReturnType<typeof vi.fn>;

  const query = <T extends HTMLElement>(selector: string) =>
    document.querySelector(selector) as T;
  const element = () => query('[data-controller="survey"]');
  const input = (name: string) =>
    query<HTMLInputElement>(`[data-name="${name}"] input`);
  const status = () => query('.connection-test__status');
  const testButton = () => query<HTMLButtonElement>('[data-test-target]');
  const dialog = () => query<HTMLDialogElement>('#turbo-confirm-dialog');

  async function mount(
    survey: Record<string, unknown>,
    initialData: Record<string, unknown> = {},
  ) {
    answers[SURVEY_URL] = survey;
    document.body.innerHTML = `
      <template id="loading-spinner"><span class="loading"></span></template>
      <form id="form"></form>
      <div data-controller="survey"
           data-survey-url-value="${SURVEY_URL}"
           data-survey-form-id-value="form"
           data-survey-connection-test-url-value="${TEST_URL}"
           data-survey-write-check-url-value="${CHECK_URL}">
        <div data-survey-target="container"></div>
      </div>
      <dialog id="turbo-confirm-dialog"><p data-confirm-message></p></dialog>
    `;
    element().setAttribute(
      'data-survey-initial-data-value',
      JSON.stringify(initialData),
    );
    query<HTMLFormElement>('#form').requestSubmit = () => {
      submitted.push(query<HTMLInputElement>('#form input').value);
    };

    app = Application.start();
    app.register('survey', SurveyController);
    await vi.waitFor(() => {
      if (!query('[data-name]')) throw new Error('not rendered');
    });
    await settle();
  }

  const settle = () => new Promise((resolve) => setTimeout(resolve, 20));

  async function type(name: string, value: string) {
    const field = input(name);
    field.value = value;
    field.dispatchEvent(new Event('input', { bubbles: true }));
    field.dispatchEvent(new Event('focusout', { bubbles: true }));
    await settle();
  }

  async function press(id: 'next' | 'complete') {
    query(`.sd-navigation__${id}-btn`).click();
    await settle();
  }

  const requestTo = (url: string) => {
    const call = fetchMock.mock.calls.find(([target]) => target === url);
    return call && JSON.parse((call[1] as RequestInit).body as string);
  };

  beforeEach(() => {
    submitted = [];
    answers = {};
    fetchMock = vi.fn(async (url: string) => {
      const answer = answers[url];
      if (answer instanceof Error) throw answer;
      return { json: async () => structuredClone(answer) };
    });
    vi.stubGlobal('fetch', fetchMock);
  });

  afterEach(async () => {
    app.stop();
    document.body.innerHTML = '';
    await settle();
    vi.unstubAllGlobals();
  });

  describe('saving', () => {
    it('submits the initial data together with the edits', async () => {
      await mount(
        { elements: [text('host'), text('port')] },
        { host: 'old', port: '80' },
      );
      const done = vi.fn();
      element().addEventListener('survey:formSubmitted', done);

      await type('host', 'new');
      await press('complete');

      expect(submitted.map((json) => JSON.parse(json))).toEqual([
        { host: 'new', port: '80' },
      ]);
      expect(done).toHaveBeenCalledTimes(1);
    });

    it('does not submit an invalid form', async () => {
      await mount({ elements: [{ ...text('host'), isRequired: true }] });

      await press('complete');

      expect(submitted).toEqual([]);
    });

    describe('with a question before data is lost', () => {
      const survey = {
        elements: [text('days')],
        confirmSubmit: {
          field: 'days',
          below: 30,
          message: 'Keep {value} days?',
        },
      };

      it('asks, and submits after a yes', async () => {
        await mount(survey, { days: '7' });

        await press('complete');
        expect(dialog().open).toBe(true);
        expect(query('[data-confirm-message]').textContent).toBe(
          'Keep 7 days?',
        );
        expect(submitted).toEqual([]);

        dialog().close('confirm');
        await settle();
        expect(submitted).toHaveLength(1);
      });

      it('keeps the form open after a no', async () => {
        await mount(survey, { days: '7' });
        const done = vi.fn();
        element().addEventListener('survey:formSubmitted', done);

        await press('complete');
        dialog().close('cancel');
        await settle();

        expect(submitted).toEqual([]);
        expect(done).not.toHaveBeenCalled();
        expect(input('days')).not.toBeNull();
      });

      it('does not ask when nothing is lost', async () => {
        await mount(survey, { days: '30' });

        await press('complete');

        expect(dialog().open).toBe(false);
        expect(submitted).toHaveLength(1);
      });
    });
  });

  // An edit is what makes the modal ask before it closes.
  it('reports an edit, but not the initial data', async () => {
    const changed = vi.fn();
    document.addEventListener('survey:valueChanged', changed);

    await mount({ elements: [text('host')] }, { host: 'old' });
    expect(changed).not.toHaveBeenCalled();

    await type('host', 'new');
    document.removeEventListener('survey:valueChanged', changed);
    expect(changed).toHaveBeenCalledTimes(1);
    expect((changed.mock.calls[0][0] as CustomEvent).detail).toEqual({
      name: 'host',
      value: 'new',
      allData: { host: 'new' },
    });
  });

  describe('the connection test', () => {
    const survey = {
      elements: [
        text('shelly_host'),
        text('password'),
        { type: 'html', name: 'test', html: TEST_BUTTON },
      ],
    };

    async function run(answer: Answer) {
      answers[TEST_URL] = answer;
      await mount(survey, { shelly_host: 'shelly.local', password: 'x' });
      testButton().click();
      await settle();
    }

    it('sends the fields under the names the probe expects', async () => {
      await run({ ok: true, message: 'Reachable' });

      expect(requestTo(TEST_URL)).toEqual({
        target: 'shelly',
        check: 'reachability',
        values: { host: 'shelly.local', password: 'x' },
      });
    });

    it.each([
      ['ok', { ok: true, message: 'Result' }],
      ['error', { ok: false, message: 'Result' }],
      ['warn', { ok: false, state: 'warn', message: 'Result' }],
    ])('shows the state %s', async (state, answer) => {
      await run(answer);

      expect(status().className).toContain(`connection-test__status--${state}`);
      expect(status().textContent).toBe('Result');
      expect(testButton().disabled).toBe(false);
    });

    it('shows a failure when the request fails', async () => {
      await run(new Error('offline'));

      expect(status().className).toContain('connection-test__status--error');
      expect(status().textContent).toBe('Check failed');
      expect(testButton().disabled).toBe(false);
    });

    it('does not read the message as HTML', async () => {
      await run({ ok: false, message: '<b>host</b>' });

      expect(status().querySelector('b')).toBeNull();
      expect(status().textContent).toBe('<b>host</b>');
    });

    it('drops the result while the user still types', async () => {
      await run({ ok: true, message: 'Reachable' });

      input('shelly_host').dispatchEvent(new Event('input', { bubbles: true }));

      expect(status().className).toBe('connection-test__status');
      expect(status().textContent).toBe('');
    });
  });

  describe('the check for a second writer', () => {
    const survey = {
      pages: [
        { elements: [text('measurement')] },
        { elements: [text('last')] },
      ],
    };

    it('holds the page and shows the message', async () => {
      answers[CHECK_URL] = { message: 'Already in use' };
      await mount(survey, { measurement: 'pv' });

      await press('next');

      expect(input('measurement')).not.toBeNull();
      expect(input('last')).toBeNull();
      expect(element().textContent).toContain('Already in use');
      expect(JSON.parse(requestTo(CHECK_URL).data)).toEqual({
        measurement: 'pv',
      });
    });

    it.each([
      ['there is no conflict', { message: null }],
      ['the request fails', new Error('offline')],
    ])('lets the page pass when %s', async (_name, answer) => {
      answers[CHECK_URL] = answer;
      await mount(survey, { measurement: 'pv' });

      await press('next');

      expect(input('last')).not.toBeNull();
    });
  });
});
