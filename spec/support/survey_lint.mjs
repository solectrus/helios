// Runs the SurveyJS linter over surveys as HELIOS serves them. Reads one JSON
// object on stdin, { "<label>": <survey JSON>, ... }, and writes the findings
// on stdout, { "<label>": ["<rule> at <path>: <message>", ...], ... }. A
// survey without findings is left out.
import { readFileSync } from 'node:fs';
import 'survey-core';
// Registers the locale, otherwise "locale": "de" counts as an invalid value.
import 'survey-core/i18n/german';
import { lintSurvey } from 'survey-core/linter';

// Markers for survey_controller.ts, which strips them before it builds the
// model.
const MARKERS = ['offerBrowserHost', 'confirmSubmit'];

const OPTIONS = {
  // The formulas of the MQTT collector use the same braces as SurveyJS, and
  // the help texts quote them.
  knownVariables: ['value', 'power'],
  rules: {
    // The sensor survey offers only the sources that are set up and keeps the
    // conditions for the others.
    'expression/unknown-choice': 'off',
    // A status sensor has nothing to filter. SurveyJS skips the empty page.
    'page/empty': 'off',
    // currency and currency_preset follow each other on purpose.
    'cycle/value-write': 'off',
  },
};

const surveys = JSON.parse(readFileSync(0, 'utf8'));
const report = {};

for (const [label, survey] of Object.entries(surveys)) {
  for (const marker of MARKERS) delete survey[marker];

  const { findings } = lintSurvey(survey, OPTIONS);
  if (findings.length === 0) continue;

  report[label] = findings.map(
    ({ ruleId, path, message }) => `${ruleId} at ${path}: ${message}`,
  );
}

process.stdout.write(JSON.stringify(report));
