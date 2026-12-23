// Offline environmental sessions; defaults remain artificial fixtures.
const SensorForecast = (() => {
  const temperature = typeof module === 'undefined' ? TemperatureReplay : require('./model.js');
  const Split = Object.freeze({TRAIN: 'train', CALIBRATION: 'calibration', TEST: 'test'});
  const Regime = Object.freeze({COUPLED: 'coupled', REVERSED: 'reversed'});
  const Units = Object.freeze({time: 's', temperature: 'degC', position: 'm', proxy: 'arbitrary'});
  const FORMAT = 1;
  const MAX_SESSION_BYTES = 1024 * 1024;
  const proxyCenter = 650;
  const proxyScale = 180;

  function session(id, split, start, phase, regime = Regime.COUPLED) {
    let value = start;
    let increment = 0.04;
    const samples = Array.from({length: 25}, (_, i) => {
      const drive = Math.sin((i + phase) / 3.1) + 0.35 * Math.cos((i + phase) / 1.7);
      const sample = {time: i * temperature.cadence, position: i * 2,
        temperature: value, proxy: proxyCenter + proxyScale * drive};
      // Constructed coupling makes a level at the origin informative about
      // future curvature. Test D deliberately reverses that construction.
      increment += 0.012 * drive * (regime === Regime.REVERSED ? -1 : 1);
      value += increment + 0.004 * Math.sin(i * 1.9 + phase);
      return sample;
    });
    return {id, split, regime, samples};
  }

  const training = [session('T1', Split.TRAIN, 19, 0), session('T2', Split.TRAIN, 20, 4),
    session('T3', Split.TRAIN, 21, 8)];
  const calibration = [session('A1', Split.CALIBRATION, 19.5, 2),
    session('A2', Split.CALIBRATION, 20.5, 6)];
  const heldOut = [session('B', Split.TEST, 21, 1.3), session('C', Split.TEST, 18.8, 5.3),
    session('D', Split.TEST, 22, 9.3, Regime.REVERSED)];
  const feature = sample => (sample.proxy - proxyCenter) / proxyScale;

  function fit(sessions) {
    if (!sessions.length || sessions.some(s => s.split !== Split.TRAIN)) {
      throw new Error('Fit requires training sessions only');
    }
    let numerator = 0;
    let denominator = 0;
    for (const s of sessions) for (const row of temperature.align(s.samples)) {
      if (!Number.isFinite(row.origin.proxy)) throw new Error('Missing training proxy at forecast origin');
      const x = feature(row.origin);
      numerator += x * (row.target.temperature - row.prediction);
      denominator += x * x;
    }
    if (!(denominator > 0)) throw new Error('Training proxy has no variation');
    if (!Number.isFinite(numerator) || !Number.isFinite(denominator)) {
      throw new Error('Training calculation must remain finite');
    }
    return numerator / denominator;
  }

  // A one-feature residual correction to the exact same temperature trend.
  // These functions take previous/current observations, never the target.
  function forecast(previous, current, coefficient) {
    const without = temperature.forecast(previous, current).prediction;
    const withProxy = Number.isFinite(current.proxy) ? without + coefficient * feature(current) : null;
    return {without, withProxy};
  }
  function align(samples, coefficient) {
    return temperature.align(samples).map(row => ({...row, ...forecast(row.previous, row.origin, coefficient)}));
  }
  const quantile = errors => [...errors].sort((a, b) => a - b)[Math.ceil(0.9 * errors.length) - 1];

  function validatePacket(packet) {
    const fields = (value, expected) => value && typeof value === 'object' && !Array.isArray(value) &&
      Object.keys(value).length === expected.length && expected.every(key => Object.hasOwn(value, key));
    if (!fields(packet, ['format', 'units', 'sessions']) || packet.format !== FORMAT ||
        !fields(packet.units, Object.keys(Units)) || Object.entries(Units).some(([k, v]) => packet.units[k] !== v)) {
      throw new Error('Expected explicit session format and supported units');
    }
    if (!Array.isArray(packet.sessions) || !packet.sessions.length || packet.sessions.length > 128) {
      throw new Error('Expected bounded sessions');
    }
    const ids = new Set();
    const sessions = packet.sessions.map(s => {
      if (!fields(s, ['id', 'split', 'regime', 'samples']) || typeof s.id !== 'string' ||
          !s.id || s.id.trim() !== s.id || ids.has(s.id) || !Object.values(Split).includes(s.split)) {
        throw new Error('Expected unique session identity and one explicit split');
      }
      ids.add(s.id);
      if (typeof s.regime !== 'string' || !s.regime.trim() || !Array.isArray(s.samples) ||
          s.samples.length < 3 || s.samples.length > 4096) throw new Error('Invalid session observations');
      const samples = s.samples.map(p => {
        if (!fields(p, ['time', 'position', 'temperature', 'proxy']) ||
            ![p.time, p.position, p.temperature].every(Number.isFinite) ||
            !(p.proxy === null || Number.isFinite(p.proxy))) throw new Error('Invalid session sample');
        return Object.freeze({...p});
      });
      if (!temperature.align(samples).length) throw new Error('Session has no eligible forecast origins');
      return Object.freeze({...s, samples: Object.freeze(samples)});
    });
    for (const split of Object.values(Split)) {
      if (!sessions.some(s => s.split === split)) throw new Error('Every split requires a session');
    }
    return Object.freeze({format: FORMAT, units: Units, sessions: Object.freeze(sessions)});
  }

  function readSessions(text) {
    if (typeof text !== 'string' || text.length > MAX_SESSION_BYTES) throw new Error('Expected bounded session JSON');
    if (new TextEncoder().encode(text).length > MAX_SESSION_BYTES) throw new Error('Expected bounded session JSON');
    const packet = validatePacket(JSON.parse(text));
    // Parse validates JSON syntax; count complete string tokens followed by a
    // colon to reject duplicate property names, including escaped spellings.
    // Strict packet fields make the expected property count unambiguous.
    let properties = 0;
    for (const token of text.matchAll(/"(?:[^"\\]|\\.)*"/g)) {
      if (/^\s*:/.test(text.slice(token.index + token[0].length))) properties++;
    }
    const expected = 3 + Object.keys(Units).length + packet.sessions.reduce((n, s) => n + 4 + 4 * s.samples.length, 0);
    if (properties !== expected) throw new Error('Ambiguous duplicate JSON properties');
    return createModel(packet);
  }

  function createModel(packet) {
    const training = packet.sessions.filter(s => s.split === Split.TRAIN);
    const calibration = packet.sessions.filter(s => s.split === Split.CALIBRATION);
    const heldOut = packet.sessions.filter(s => s.split === Split.TEST);
    const coefficient = fit(training);
    if (!Number.isFinite(coefficient)) throw new Error('Non-finite training fit');
    const calibrated = calibration.flatMap(s => align(s.samples, coefficient));
    if (calibrated.some(row => row.withProxy === null)) throw new Error('Missing calibration proxy at forecast origin');
    if (calibrated.some(row => !Number.isFinite(row.without) || !Number.isFinite(row.withProxy))) {
      throw new Error('Non-finite calibration prediction');
    }
    const radii = Object.freeze({without: quantile(calibrated.map(r => Math.abs(r.target.temperature - r.without))),
      withProxy: quantile(calibrated.map(r => Math.abs(r.target.temperature - r.withProxy)))});
    if (!Object.values(radii).every(Number.isFinite)) throw new Error('Non-finite calibration radii');

    function summarize(rows) {
      // Both arms use identical origins. Missing proxy forecasts are explicitly
      // unavailable and excluded from both arms of this paired comparison.
      const paired = rows.filter(r => r.withProxy !== null);
      if (!paired.length) return {count: 0, unavailable: rows.length};
      const mean = key => paired.reduce((n, r) => n + Math.abs(r.target.temperature - r[key]), 0) / paired.length;
      const coverage = key => paired.filter(r => Math.abs(r.target.temperature - r[key]) <= radii[key]).length;
      const without = mean('without');
      const withProxy = mean('withProxy');
      return {count: paired.length, unavailable: rows.length - paired.length, without, withProxy,
        persistence: mean('baseline'), delta: withProxy - without,
        coveredWithout: coverage('without'), coveredWith: coverage('withProxy')};
    }
    const evaluation = heldOut.map(s => Object.freeze({...s,
      rows: Object.freeze(align(s.samples, coefficient).map(Object.freeze))}));
    if (evaluation.some(s => s.rows.some(r => !Number.isFinite(r.without) ||
        !(r.withProxy === null || Number.isFinite(r.withProxy))))) throw new Error('Non-finite test prediction');
    const serialize = () => JSON.stringify(packet);
    return Object.freeze({Split, Regime, Units, FORMAT, proxyCenter, proxyScale,
      training: Object.freeze(training), calibration: Object.freeze(calibration), heldOut: Object.freeze(heldOut),
      evaluation: Object.freeze(evaluation), feature, fit, forecast, align, coefficient, radii, summarize,
      serialize, readSessions});
  }
  return createModel(validatePacket({format: FORMAT, units: Units,
    sessions: [...training, ...calibration, ...heldOut]}));
})();
if (typeof module !== 'undefined') module.exports = SensorForecast;
