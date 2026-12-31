export const DiagnosticImports = Object.freeze([
  "KGEN_CompilerRT_GetStackTrace",
  "write",
  "dup",
  "fdopen",
  "fflush",
  "fclose",
  "KGEN_CompilerRT_fprintf",
]);

export function compilerImports({alloc, free, range}) {
  const env = {
    KGEN_CompilerRT_AlignedAlloc: alloc,
    KGEN_CompilerRT_AlignedFree: free,
    __multi3: (out, al, ah, bl, bh) => {
      const a = (BigInt.asUintN(64, ah) << 64n) | BigInt.asUintN(64, al);
      const b = (BigInt.asUintN(64, bh) << 64n) | BigInt.asUintN(64, bl);
      const result = BigInt.asUintN(128, a * b);
      const bytes = range(out, 16);
      const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
      view.setBigUint64(0, BigInt.asUintN(64, result), true);
      view.setBigUint64(8, result >> 64n, true);
    },
  };
  for (const name of DiagnosticImports)
    env[name] = () => {
      throw new Error(`Unsupported Mojo diagnostic path: ${name}; module must be discarded`);
    };
  return env;
}
