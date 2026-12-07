// An intentionally small Marko-AST -> Moxi experiment, not a Marko translator.
const fs = require('node:fs');
const path = require('node:path');
const { compileFileSync } = require('@marko/compiler');
const translator = require.resolve('marko/translator');
const literal = JSON.stringify;
const value = (code, type, writable = false) => ({ code, type, writable });
const truth = x => x.type === 'Bool' ? x.code : `(${x.code} != ${x.type === 'String' ? '""' : '0'})`;
const string = x => x.type === 'String' ? x.code : `String(${x.code})`;

class Compiler {
  constructor(sites = { next: 1 }, row = false) {
    this.fields = []; this.nodes = []; this.regions = []; this.collections = [];
    this.serial = 0; this.stack = []; this.sites = sites; this.row = row;
  }
  error(n, message) {
    throw new Error(`${this.file}:${n?.loc?.start.line || 1}:${(n?.loc?.start.column || 0) + 1}: ${message}`);
  }
  require(ok, n, message) { if (!ok) this.error(n, message); }
  expression(n, env, inputs) {
    const e = x => this.expression(x, env, inputs);
    switch (n?.type) {
      case 'StringLiteral': return value(literal(n.value), 'String');
      case 'NumericLiteral':
        this.require(Number.isSafeInteger(n.value), n, 'Only safe integer literals are supported');
        return value(String(n.value), 'Int');
      case 'BooleanLiteral': return value(n.value ? 'True' : 'False', 'Bool');
      case 'Identifier':
        this.require(Object.hasOwn(env, n.name), n, `Unknown value ${n.name}`);
        this.require(!env[n.name].collection && !env[n.name].properties, n, 'Records/collections require a supported property, for of, or collection assignment');
        return env[n.name];
      case 'MemberExpression': {
        const record = env[n.object.name]?.properties;
        if (record) {
          this.require(!n.computed && Object.hasOwn(record, n.property.name), n, 'Unknown or computed record property');
          return record[n.property.name];
        }
        this.require(!n.computed && n.object.name === 'input' && Object.hasOwn(inputs, n.property.name), n, 'Only supplied input properties are supported');
        return inputs[n.property.name];
      }
      case 'UnaryExpression': {
        this.require(n.operator === '!', n, 'Only ! is supported');
        return value(`(not ${truth(e(n.argument))})`, 'Bool');
      }
      case 'ConditionalExpression': {
        const a = e(n.consequent), b = e(n.alternate);
        this.require(a.type === b.type, n, 'Conditional branches must have the same type');
        return value(`(${a.code} if ${truth(e(n.test))} else ${b.code})`, a.type);
      }
      case 'BinaryExpression': {
        const a = e(n.left), b = e(n.right);
        this.require(a.type === b.type && ['===', '!==', '+', '>', '>=', '<', '<='].includes(n.operator), n, 'Unsupported binary expression');
        this.require(n.operator !== '+' || a.type !== 'Bool', n, 'Boolean addition is unsupported');
        const op = { '===': '==', '!==': '!=' }[n.operator] || n.operator;
        return value(`(${a.code} ${op} ${b.code})`, op === '+' ? a.type : 'Bool');
      }
      case 'LogicalExpression': {
        this.require(['&&', '||'].includes(n.operator), n, 'Unsupported logical operator');
        const a = e(n.left), b = e(n.right);
        this.require(a.type === 'Bool' && b.type === 'Bool', n, 'Logical operators require booleans in this subset');
        return value(`(${a.code} ${n.operator === '&&' ? 'and' : 'or'} ${b.code})`, 'Bool');
      }
      case 'CallExpression': {
        this.require(n.callee.type === 'MemberExpression' && !n.callee.computed && n.callee.property.name === 'trim' && n.arguments.length === 0, n, 'Only string.trim() calls are supported');
        const a = e(n.callee.object);
        this.require(a.type === 'String', n, 'trim() requires a string');
        return value(`String(${a.code}.strip())`, 'String');
      }
      case 'TemplateLiteral': {
        const parts = [];
        n.quasis.forEach((q, i) => { parts.push(literal(q.value.cooked)); if (i < n.expressions.length) parts.push(string(e(n.expressions[i]))); });
        return value(`(${parts.join(' + ')})`, 'String');
      }
      default: this.error(n, `Unsupported expression ${n?.type}`);
    }
  }
  writable(n, env, inputs) {
    const x = this.expression(n, env, inputs);
    this.require(x.writable, n, 'Binding/assignment requires a writable value');
    return x;
  }
  field(name, initial, region) {
    const field = { name: `s${this.serial++}_${name}`, type: initial.type, initial: initial.code, region };
    this.fields.push(field);
    return value(`self.${field.name}`, field.type, true);
  }
  collection(n, name, region) {
    this.require(!region && !this.row && n.elements.length > 0 && n.elements.length <= 32, n, 'Collections require 1–32 literal records at root scope');
    const rows = n.elements.map(row => {
      this.require(row?.type === 'ObjectExpression' && row.properties.length > 0, row || n, 'Collections require literal records');
      const properties = Object.create(null);
      for (const p of row.properties) {
        this.require(p.type === 'ObjectProperty' && !p.computed && !p.shorthand && p.key.type === 'Identifier' && /^[A-Za-z_][A-Za-z0-9_]*$/.test(p.key.name) && !Object.hasOwn(properties, p.key.name), p, 'Record properties must be unique plain identifiers');
        this.require(['StringLiteral', 'NumericLiteral', 'BooleanLiteral'].includes(p.value.type), p, 'Record values must be scalar literals');
        properties[p.key.name] = this.expression(p.value, {}, {});
      }
      return properties;
    });
    const properties = Object.keys(rows[0]).map((name, i) => ({ name, field: `p${i}_${name}`, type: rows[0][name].type }));
    this.require(rows.every(row => Object.keys(row).length === properties.length && properties.every(p => row[p.name]?.type === p.type)), n, 'Collection records must have the same property names and types');
    const collection = { item: `DraftItem${this.collections.length}`, properties, rows, filters: [], source: n, file: this.file };
    this.collections.push(collection);
    const result = this.field(name, value('', `List[${collection.item}]`), region);
    this.fields[this.fields.length - 1].collection = collection;
    return { ...result, collection };
  }
  collectionAssignment(n, target, slot) {
    const c = target.collection, call = n.right;
    this.require(call.type === 'CallExpression' && call.callee.type === 'MemberExpression' && !call.callee.computed && call.callee.object.type === 'Identifier' && call.callee.object.name === n.left.name, n, 'Collection assignments must reverse or filter the same collection');
    if (call.callee.property.name === 'toReversed' && call.arguments.length === 0) {
      return `var reordered${slot} = List[${c.item}]()\nfor i in range(len(${target.code}) - 1, -1, -1):\n    reordered${slot}.append(${target.code}[i])\n${target.code} = reordered${slot}^`;
    }
    const predicate = call.arguments[0], body = predicate?.body;
    this.require(call.callee.property.name === 'filter' && call.arguments.length === 1 && predicate?.type === 'ArrowFunctionExpression' && !predicate.async && predicate.params.length === 1 && predicate.params[0].type === 'Identifier' && body?.type === 'BinaryExpression' && body.operator === '!==' && body.left.type === 'MemberExpression' && !body.left.computed && body.left.object.name === predicate.params[0].name, n, 'Only toReversed() and filter(item => item.key !== literal) are supported');
    const property = c.properties.find(p => p.name === body.left.property.name);
    this.require(property && ['StringLiteral', 'NumericLiteral'].includes(body.right.type), body, 'Removal needs a literal string/integer key');
    const key = this.expression(body.right, {}, {});
    this.require(key.type === property.type, body, 'Removal key type differs');
    c.filters.push({ property: property.name, source: body });
    return `var retained${slot} = List[${c.item}]()\nfor item in ${target.code}:\n    if item.${property.field} != ${key.code}:\n        retained${slot}.append(item)\n${target.code} = retained${slot}^`;
  }
  attributes(n, allowed) {
    const attrs = Object.create(null);
    for (const a of n.attributes) {
      this.require(a.type === 'MarkoAttribute' && allowed.includes(a.name) && !Object.hasOwn(attrs, a.name) && !a.modifier, a, `Unsupported or duplicate attribute ${a.name || a.type}`);
      attrs[a.name] = a;
    }
    return attrs;
  }
  text(body, env, inputs) {
    const parts = body.map(n => {
      if (n.type === 'MarkoText') return literal(n.value.replace(/\s+/g, ' '));
      this.require(n.type === 'MarkoPlaceholder' && n.escape, n, 'Only text and escaped placeholders are supported here');
      return string(this.expression(n.value, env, inputs));
    });
    return parts.length ? `String((${parts.join(' + ')}).strip())` : '""';
  }
  statements(n, env, inputs) {
    this.require(n.type === 'FunctionExpression' && !n.async && !n.generator && n.params.length === 0, n, 'onClick requires a synchronous zero-argument function');
    this.require(n.body.body.length > 0, n, 'Empty handlers are unsupported');
    return n.body.body.map((s, slot) => {
      this.require(s.type === 'ExpressionStatement', s, 'Handlers support assignments and integer increments only');
      const a = s.expression;
      if (a.type === 'UpdateExpression') {
        const x = this.writable(a.argument, env, inputs);
        this.require(x.type === 'Int' && a.operator === '++', a, 'Only integer ++ is supported');
        return `${x.code} += 1`;
      }
      this.require(a.type === 'AssignmentExpression' && a.operator === '=', a, 'Only = assignments and ++ are supported');
      if (a.left.type === 'Identifier' && env[a.left.name]?.collection) return this.collectionAssignment(a, env[a.left.name], slot);
      const x = this.writable(a.left, env, inputs), y = this.expression(a.right, env, inputs);
      this.require(x.type === y.type, a, 'Assignment types differ');
      return `${x.code} = ${y.code}`;
    });
  }
  fileBody(filename, inputs, region = null) {
    const prior = this.file;
    this.file = path.resolve(filename);
    this.require(!this.stack.includes(this.file), null, 'Recursive components are unsupported');
    this.stack.push(this.file);
    const ast = compileFileSync(this.file, { output: 'source', ast: true, code: false, translator }).ast;
    const env = Object.create(null), imports = Object.create(null);
    const result = this.body(ast.program.body, env, inputs, imports, region);
    this.stack.pop(); this.file = prior;
    return result;
  }
  body(body, env, inputs, imports, region) {
    let returned;
    for (const n of body) {
      if (n.type === 'ImportDeclaration') {
        this.require(!this.row, n, 'Loop bodies support controls with row properties only');
        this.require(n.specifiers.length === 1 && n.specifiers[0].type === 'ImportDefaultSpecifier' && /^\.\/[^/]+\.marko$/.test(n.source.value), n, 'Only sibling .marko default imports are supported');
        imports[n.specifiers[0].local.name] = path.resolve(path.dirname(this.file), n.source.value);
        continue;
      }
      if (n.type === 'MarkoText' && !n.value.trim()) continue;
      this.require(n.type === 'MarkoTag' && n.name.type === 'StringLiteral' && !n.arguments?.length && (n.name.value === 'for' || !n.body.params.length) && !n.attributeTags.length, n, 'Unsupported tag structure');
      const tag = n.name.value;
      this.require(!this.row || ['p', 'label', 'button', 'input'].includes(tag), n, 'Loop bodies support controls with row properties only');
      const declare = x => {
        this.require(n.var?.type === 'Identifier' && !Object.hasOwn(env, n.var.name), n, 'Tag variable must be a new identifier');
        env[n.var.name] = x;
      };
      if (['let', 'const', 'return'].includes(tag)) {
        const a = this.attributes(n, ['value']).value;
        this.require(a && !n.body.body.length, n, `${tag} needs a value and no body`);
        const x = tag === 'let' && !a.bound && a.value.type === 'ArrayExpression' ? this.collection(a.value, n.var?.name || 'rows', region) : this.expression(a.value, env, inputs);
        if (tag === 'return') {
          this.require(!returned && !n.var && a.bound && x.writable, n, 'Only one unconditional writable return is supported');
          returned = x;
        } else if (tag === 'const') {
          this.require(!a.bound, a, 'const cannot be bound'); declare({ ...x, writable: false });
        } else {
          // A controllable let aliases a supplied binding; a literal input initializes local state.
          this.require(!a.bound || (a.value.type === 'MemberExpression' && a.value.object.name === 'input'), a, 'Controllable let must bind input.property');
          declare(x.collection || (a.bound && x.writable) ? x : this.field(n.var?.name || 'value', x, region));
        }
        continue;
      }
      if (Object.hasOwn(imports, tag)) {
        this.require(!n.body.body.length, n, 'Component body content is unsupported');
        const supplied = Object.create(null);
        for (const a of n.attributes) {
          this.require(a.type === 'MarkoAttribute' && !a.default && !a.modifier && !Object.hasOwn(supplied, a.name), a, 'Unsupported component attribute');
          const x = a.bound ? this.writable(a.value, env, inputs) : this.expression(a.value, env, inputs);
          // Reactive readonly props need a separate implementation; do not quietly freeze them.
          this.require(a.bound || ['StringLiteral', 'NumericLiteral', 'BooleanLiteral'].includes(a.value.type), a, 'Unbound props must be literals in this experiment');
          supplied[a.name] = { ...x, writable: !!a.bound };
        }
        const result = this.fileBody(imports[tag], supplied, region);
        if (n.var) { this.require(result, n, 'Child has no return'); declare(result); }
        continue;
      }
      this.require(!n.var, n, `Tag variables unsupported on ${tag}`);
      if (tag === 'for') {
        const attrs = this.attributes(n, ['of', 'by']), c = env[attrs.of?.value.name]?.collection;
        this.require(!region && c && !attrs.of.bound && attrs.of.value.type === 'Identifier' && attrs.by?.value.type === 'StringLiteral' && !attrs.by.bound && n.body.params.length === 1 && n.body.params[0].type === 'Identifier', n, 'for requires a root literal-record collection, one row parameter, and by="keyProperty"');
        this.require(!c.loop, n, 'A collection supports one keyed loop');
        const key = c.properties.find(p => p.name === attrs.by.value.value);
        this.require(key && ['String', 'Int'].includes(key.type), n, 'Loop key must be a string/integer property');
        this.require(new Set(c.rows.map(row => row[key.name].code)).size === c.rows.length, n, 'Loop keys must be unique');
        const child = new Compiler(this.sites, true);
        child.file = this.file;
        // The literal key set is closed: assign unique Moxi integer slots once,
        // then move each slot with its row. Source key values stay readonly.
        child.fields = [{ name: '_source_key', type: 'Int' }, ...c.properties.map(p => ({ name: p.field, type: p.type }))];
        const properties = Object.create(null);
        for (const p of c.properties) properties[p.name] = value(`self.${p.field}`, p.type, p !== key);
        const loop = { id: this.sites.next++, tag: 'for', collection: c, binding: env[attrs.of.value.name], key, child, source: `${path.basename(this.file)}:${n.loc.start.line}` };
        c.loop = loop;
        child.body(n.body.body, { [n.body.params[0].name]: { properties } }, {}, {}, null);
        this.nodes.push(loop);
        continue;
      }
      if (tag === 'if') {
        const a = this.attributes(n, ['value']).value;
        this.require(a && !a.bound, n, 'if requires an unbound condition');
        const r = { name: `mounted${this.regions.length}`, condition: truth(this.expression(a.value, env, inputs)), parent: region };
        this.regions.push(r);
        const result = this.body(n.body.body, { ...env }, inputs, { ...imports }, r);
        this.require(!result, n, 'Conditional returns are unsupported');
        continue;
      }
      this.require(['p', 'label', 'button', 'input'].includes(tag), n, `Unsupported tag ${tag}`);
      const a = this.attributes(n, tag === 'input' ? ['value', 'type', 'checked', 'aria-label'] : tag === 'button' ? ['disabled', 'onClick'] : []);
      const node = { id: this.sites.next++, tag, region, source: `${path.basename(this.file)}:${n.loc.start.line}` };
      if (tag === 'input') {
        this.require(!n.body.body.length, n, 'Input cannot have body content');
        const kind = a.type?.value;
        this.require(!kind || (kind.type === 'StringLiteral' && ['checkbox', 'text'].includes(kind.value) && !a.type.bound), n, 'Only text and checkbox inputs are supported');
        node.tag = kind?.value === 'checkbox' ? 'checkbox' : 'input';
        const binding = a[node.tag === 'checkbox' ? 'checked' : 'value'];
        this.require(binding?.bound && !(a.checked && a.value), n, 'Input needs exactly one writable value/checked binding');
        node.binding = this.writable(binding.value, env, inputs);
        this.require(node.binding.type === (node.tag === 'checkbox' ? 'Bool' : 'String'), n, 'Wrong input binding type');
        if (a['aria-label']) {
          this.require(!a['aria-label'].bound, n, 'aria-label cannot be bound');
          node.label = this.expression(a['aria-label'].value, env, inputs);
          this.require(node.label.type === 'String', n, 'aria-label must be a string');
        }
      } else {
        node.text = this.text(n.body.body, env, inputs);
        if (tag === 'button') {
          this.require(a.onClick && !a.onClick.bound && !a.disabled?.bound, n, 'Button requires onClick; bound attributes unsupported');
          node.actions = this.statements(a.onClick.value, env, inputs);
          node.enabled = a.disabled ? `(not ${truth(this.expression(a.disabled.value, env, inputs))})` : 'True';
        }
      }
      this.nodes.push(node);
    }
    return returned;
  }
  generate(filename, name) {
    this.fileBody(filename, Object.create(null));
    for (const c of this.collections) {
      this.file = c.file;
      this.require(c.loop, c.source, 'A record collection requires one keyed loop');
      for (const filter of c.filters) this.require(filter.property === c.loop.key.name, filter.source, 'Removal must filter the loop key property');
    }
    const imports = this.collections.length ? ['from std.collections import List', 'from moxi.authoring import Screen, UI, Pane, Action'] : ['from moxi.authoring import Screen, UI'];
    const lines = ['# Generated by compile.cjs. Edit the .marko sources.', ...imports, ''];
    for (const c of this.collections) lines.push(c.loop.child.emit(c.item), '');
    lines.push(this.emit(name));
    const manifest = this.nodes.flatMap(({ id, tag, source, collection }) => [
      { sourceKey: `tag${id}`, tag, source },
      ...(tag === 'for' ? collection.loop.child.nodes.map(n => ({ sourceKey: `tag${n.id}`, tag: n.tag, source: n.source, loop: `tag${id}`, keyProperty: collection.loop.key.name })) : []),
    ]);
    return { code: lines.join('\n') + '\n', manifest };
  }
  emit(name) {
    const lines = [`struct ${name}(${this.row ? 'Pane' : 'Screen'}):`];
    const put = (n, s) => lines.push(...s.split('\n').map(line => '    '.repeat(n) + line));
    if (this.row) put(1, 'comptime Context = NoneType');
    for (const f of this.fields) put(1, `var ${f.name}: ${f.type}`);
    for (const r of this.regions) put(1, `var ${r.name}: Bool`);
    put(1, `def __init__(out self${this.row ? this.fields.map(f => `, ${f.name}: ${f.type}`).join('') : ''}):`);
    if (!this.fields.length && !this.regions.length) put(2, 'pass');
    for (const f of this.fields) {
      if (f.collection) {
        put(2, `self.${f.name} = ${f.type}()`);
        f.collection.rows.forEach((row, i) => put(2, `self.${f.name}.append(${f.collection.item}(${i + 1}, ${f.collection.properties.map(p => row[p.name].code).join(', ')}))`));
      } else put(2, `self.${f.name} = ${this.row ? f.name : f.initial}`);
    }
    for (const r of this.regions) put(2, `self.${r.name} = False`);
    if (this.regions.length) put(2, 'self.settle()');
    if (this.collections.length) {
      put(1, 'def __init__(out self, *, copy: Self):');
      for (const f of this.fields) put(2, `self.${f.name} = copy.${f.name}${f.collection ? '.copy()' : ''}`);
      for (const r of this.regions) put(2, `self.${r.name} = copy.${r.name}`);
    }
    if (this.regions.length) {
      // Marko-local values restart on a conditional mount. The production host
      // owns control/editor lifetimes; this method only settles model values.
      put(1, 'def settle(mut self):');
      for (const r of this.regions) {
        put(2, `var next_${r.name} = ${r.parent ? `self.${r.parent.name} and ` : ''}${r.condition}`);
        const local = this.fields.filter(f => f.region === r);
        if (local.length) {
          put(2, `if next_${r.name} and not self.${r.name}:`);
          for (const f of local) put(3, `self.${f.name} = ${f.initial}`);
        }
        put(2, `self.${r.name} = next_${r.name}`);
      }
    }
    for (const n of this.nodes.filter(n => ['input', 'button', 'checkbox'].includes(n.tag))) {
      const argument = n.tag === 'input' ? ', value: String' : n.tag === 'checkbox' ? ', value: Bool' : '';
      put(1, `def handle${n.id}(mut self${argument}):`);
      if (n.tag === 'button') for (const action of n.actions) put(2, action);
      else put(2, `${n.binding.code} = value`);
      if (this.regions.length) put(2, 'self.settle()');
    }
    for (const n of this.nodes.filter(n => n.tag === 'for')) {
      put(1, `def route${n.id}(mut self, key: Int, action: Action[${n.collection.item}]):`);
      put(2, `for i in range(len(${n.binding.code})):`);
      put(3, `if ${n.binding.code}[i]._source_key == key:`);
      put(4, 'var context: NoneType = None');
      put(4, `action(${n.binding.code}[i], context)`);
      put(4, 'return');
    }
    put(1, `def render(self, mut ui: UI[Self]${this.row ? ', context: NoneType' : ''}):`);
    if (!this.nodes.length) put(2, 'pass');
    for (const n of this.nodes) {
      let indent = 2;
      if (n.region) { put(2, `if self.${n.region.name}:`); indent = 3; }
      // Source slots stay stable when a conditional sibling disappears. They
      // are keys, not runtime control IDs; remount gets a fresh host ID.
      put(indent, `ui.begin_scope("tag${n.id}")`);
      if (n.tag === 'for') {
        put(indent, `for item in ${n.binding.code}:`);
        put(indent + 1, `ui.child(item, None, Self.route${n.id}, key=item._source_key)`);
      }
      else if (n.tag === 'input') put(indent, `ui.text_input(${n.label?.code || '""'}, ${n.binding.code}, Self.handle${n.id}, show_label=False)`);
      else if (n.tag === 'checkbox') put(indent, `ui.checkbox(${n.label?.code || '""'}, ${n.binding.code}, Self.handle${n.id}, show_label=False)`);
      else if (n.tag === 'button') put(indent, `ui.button(${n.text}, Self.handle${n.id}, ${n.enabled})`);
      else put(indent, `ui.label(${n.text})`);
      put(indent, 'ui.end_scope()');
    }
    return lines.join('\n');
  }
}
function compile(filename, name, directory) {
  const result = new Compiler().generate(filename, name);
  fs.mkdirSync(directory, { recursive: true });
  fs.writeFileSync(path.join(directory, `${name}.mojo`), result.code);
  fs.writeFileSync(path.join(directory, `${name}.json`), JSON.stringify(result.manifest, null, 2) + '\n');
  return result;
}
module.exports = { Compiler, compile };
if (require.main === module) {
  const out = path.join(__dirname, 'generated');
  for (const [file, name] of [['counters', 'Counters'], ['greeting-form', 'GreetingForm'], ['drafts', 'Drafts']]) {
    const result = compile(path.join(__dirname, 'examples', file + '.marko'), name, out);
    console.log(`${file}.marko -> ${name}.mojo (${result.manifest.length} source sites)`);
  }
}
