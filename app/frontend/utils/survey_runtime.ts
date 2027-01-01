// Re-exports the parts of SurveyJS that HELIOS uses. A dynamic import() of a
// package keeps its whole namespace, for 'survey-core/themes' even all shipped
// themes. Importing this module instead leaves Rolldown with named exports, so
// it can tree-shake the rest away.
export { Model, surveyLocalization } from 'survey-core';
export { BorderlessDark, BorderlessLight } from 'survey-core/themes';
export { renderSurvey } from 'survey-js-ui';

// Side-effect import: registers the German translations.
import 'survey-core/i18n/german';
