// Turns an Atelier template canvas into one self-contained HTML file (a static snapshot).
// Stop-gap until `atelier export` exists upstream (pdcgomes/atelier).
//
// Buttons post comments to the artifact (tools/canvas/bridge.ts); the artifact must declare `comments: {}`.
// A checklist's ticks are saved in the artifact's database; that artifact must also declare `db: {}`.
// Usage: REPO_URL=https://github.com/<owner>/uboat-workshop ATELIER_DIR=/path/to/atelier node tools/canvas/export.mjs .atelier/roadmap.canvas.json dist/canvas/index.html [theme-id]
// Needs an atelier checkout with `npm install` done (for esbuild, react and the kit).
import { readFileSync, writeFileSync, mkdtempSync } from 'node:fs';
import { createRequire } from 'node:module';
import { join, resolve } from 'node:path';
import { tmpdir } from 'node:os';
import { fileURLToPath } from 'node:url';

const [, , input, out, theme = 'neon-dusk'] = process.argv;
const atelier = resolve(process.env.ATELIER_DIR ?? '../atelier');
const { build } = createRequire(join(atelier, 'package.json'))('esbuild');
// A template canvas (.json) is data; a custom one (.tsx) is bundled as it is, with the kit.
const custom = /\.tsx$/.test(input);
const data = custom ? { template: 'custom', title: /title:\s*'([^']+)'/.exec(readFileSync(input, 'utf8'))?.[1] } : JSON.parse(readFileSync(input, 'utf8'));


const dir = mkdtempSync(join(tmpdir(), 'canvas-export-'));
const boot = join(dir, 'boot.tsx');
writeFileSync(boot, `
import { start } from ${JSON.stringify(join(atelier, 'packages/kit/src/runtime.tsx'))};
import { receive, getState } from ${JSON.stringify(join(atelier, 'packages/kit/src/bridge.ts'))};
import themes from ${JSON.stringify(join(atelier, 'packages/themes/themes.json'))};
const data = ${JSON.stringify(data)};
${custom ? `import { templates } from ${JSON.stringify(join(atelier, 'templates/index.ts'))};
import Custom from ${JSON.stringify(resolve(input))};
(templates as any).custom = { View: Custom };` : ''}
const repo = ${JSON.stringify(process.env.REPO_URL ?? '')};
const theme = (themes as any[]).find((t) => t.id === ${JSON.stringify(theme)});
import { makePost, savedForms } from ${JSON.stringify(fileURLToPath(new URL('./bridge.ts', import.meta.url)))};
(globalThis as any).__atRepo = repo;
const post = makePost(data.title ?? 'Canvas', repo, receive, getState, data.template === 'checklist');
start(post, { canvas: { kind: 'template', template: data.template, data }, theme, state: savedForms(data.title ?? 'Canvas'), sessions: [] }, async () => ({}));
`);
// The claude.ai viewer opens only real <a href> taps; a script-made click does nothing.
// So swap the kit's Link (a button that posts openFile/openUrl) for a real link:
// files go to their page on GitHub, web links open as they are.
const realLinks = {
  name: 'real-links',
  setup(b) {
    b.onLoad({ filter: /packages[\\/]kit[\\/]src[\\/]text\.tsx$/ }, (a) => {
      const src = readFileSync(a.path, 'utf8');
      const re = /export function Link\([\s\S]*?\n}\n/;
      if (!re.test(src)) throw new Error('real-links: Link not found in text.tsx');
      const link = `export function Link({ href, path, line, children }: { href?: string; path?: string; line?: number; children?: ReactNode }) {
  const repo = (globalThis as any).__atRepo as string | undefined;
  const url = href ?? (path && repo ? repo + '/blob/main/' + path.replace(/^\\.\\//, '') + (line ? '#L' + line : '') : undefined);
  const label = children ?? path?.split('/').pop() ?? href;
  if (!url || !/^https:\\/\\//.test(url)) return <span className="at-link" title={path ?? href}>{label}</span>;
  return <a className="at-link" href={url} target="_blank" rel="noopener noreferrer" title={path ?? href}>{label}</a>;
}
`;
      return { contents: src.replace(re, link), loader: 'tsx' };
    });
  },
};
// Pictures are served beside the page, under the path they have in the project.
const pictures = {
  name: 'pictures',
  setup(b) {
    b.onLoad({ filter: /packages[\\/]kit[\\/]src[\\/]bridge\.ts$/ }, (a) => {
      const src = readFileSync(a.path, 'utf8');
      const re = /export function fileUrl\([\s\S]*?\n}\n/;
      if (!re.test(src)) throw new Error('pictures: fileUrl not found in bridge.ts');
      return { contents: src.replace(re, 'export function fileUrl(path: string): Promise<string> { return Promise.resolve(path); }\n'), loader: 'ts' };
    });
  },
};
const r = await build({
  plugins: [realLinks, pictures],
  alias: { atelier: join(atelier, 'packages/kit/src/index.ts'), 'atelier/templates': join(atelier, 'templates/index.ts') },
  entryPoints: [boot], bundle: true, format: 'iife', minify: true, write: false, jsx: 'automatic',
  define: { 'process.env.NODE_ENV': '"production"' },
  nodePaths: [join(atelier, 'node_modules')], loader: { '.json': 'json' }, logLevel: 'error',
});
const js = r.outputFiles[0].text.replace(/<\/script/gi, '<\\/script');
// Checklists are used on phones: thumb-sized ticks and copy buttons, readable detail.
const touch = '<style>@media (pointer:coarse){body .at-ask button,body [role=tab]{min-height:40px;padding-inline:12px}body .at-form :is(label,button){min-height:44px}}</style>';
const css = data.template !== 'checklist' ? touch : `<style>
body .at-check{font-size:15px;line-height:1.4;min-height:44px}body .at-check input{width:24px;height:24px;border-width:2px}body .at-check input[type=checkbox]:checked::after{font-size:16px}
body .at-codeblock pre{font-size:15px;white-space:pre-wrap;overflow-wrap:anywhere}body .at-codeblock-head span{visibility:hidden}body .at-codeblock-head button{min-height:44px;min-width:64px;font-size:14px}
body a.at-link{display:inline-flex;align-items:center;min-height:44px;font-size:14px}body .at-panel{font-size:14px}
</style>`;
const esc = (s) => String(s).replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c]);
const search = process.env.SEARCH ?? `${data.title ?? 'Roadmap'}: what is done, what is being made now, what comes next and later, open questions, who works on what, decisions and a log.`;
writeFileSync(out, `<!DOCTYPE html>\n<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>${esc(data.title ?? 'Canvas')}</title><meta name="claude:search" content="${esc(search)}">${css}</head><body><div id="root"></div><script>${js}</script></body></html>\n`);
console.log(out, (js.length / 1024).toFixed(0) + ' KB');
