import { h, createContext } from "preact";
import { useContext } from "preact/hooks";
import htm from "htm";
import { makeT } from "../i18n.js";

export const html = htm.bind(h);
export const LanguageContext = createContext(makeT("en"));
export const useT = () => useContext(LanguageContext);
