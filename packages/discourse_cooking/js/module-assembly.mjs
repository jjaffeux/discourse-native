import vm from 'node:vm';

// Named imports catch absent exports at build time. The VM checks that each
// implementation is callable before any request can select it.
export function assembleModules(modules) {
  const imports = [];
  const checks = [];
  const entries = [];
  for (const [index, module] of modules.entries()) {
    const capability = module.stage === 'syntax' ? 'setup' : 'transform';
    const implementation = `implementation${index}`;
    const path = module.importPath || `./modules/${module.source}`;
    const error = JSON.stringify(`Invalid module implementation: ${module.id}`);

    imports.push(`import { ${capability} as ${implementation} } from '${path}';`);
    checks.push(`if(typeof ${implementation} !== 'function') throw Error(${error});`);
    entries.push(
      `${JSON.stringify(module.id)}:{...${JSON.stringify(module)},implementation:{${capability}:${implementation}}}`
    );
  }
  return [
    imports.join('\n'),
    checks.join('\n'),
    `export const bundledModules = {${entries.join(',')}};\n`,
  ].join('\n');
}

export function validateBundle(bundle) {
  const result = vm.runInNewContext(bundle, Object.create(null), {
    timeout: 1000,
    contextCodeGeneration: { strings: false, wasm: false },
  });
  if (result !== 'ready') throw Error('Bundle did not initialize');
}
