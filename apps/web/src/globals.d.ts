declare const __QUOIN_VERSION__: string;
interface ImportMetaEnv { readonly PROD: boolean; }
interface ImportMeta { readonly env: ImportMetaEnv; }
declare module "*.json?raw" { const text: string; export default text; }
