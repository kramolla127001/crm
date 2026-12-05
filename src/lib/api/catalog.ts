import { gateway } from "../local-client";

export interface CatalogProductSuggestion {
 id:string; article:string; product_url:string;
 /** External website category: does not control the CRM funnel. */
 category:string;
}
/** Restricted to active catalog records and users who can create tasks. */
export const searchCatalogProducts=(query:string)=>
 gateway<CatalogProductSuggestion[]>("product_suggest",{query});

export interface CatalogRow {
  id: string;
  article: string;
  category: string;
  category_code: string;
  product_url: string;
  active: boolean;
  updated_at: string;
}
