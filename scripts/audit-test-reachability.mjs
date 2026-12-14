#!/usr/bin/env node
// Review aid only: never excludes tests, never interprets a failed assertion as obsolete.
import fs from "node:fs";
import path from "node:path";
import ts from "typescript";
const root=path.resolve(import.meta.dirname,"..");
const rel=p=>path.relative(root,p).split(path.sep).join("/");
const full=p=>path.join(root,p);
const walk=p=>fs.readdirSync(full(p),{withFileTypes:true}).flatMap(e=>e.isDirectory()?walk(p+"/"+e.name):[p+"/"+e.name]);
const inventory=JSON.parse(fs.readFileSync(full("docs/quality/TEST_INVENTORY.json"),"utf8"));
const paths=[...walk("src"),...walk("supabase/functions"),...walk("scripts"),...walk("docs")];
const sources=new Set(paths.filter(p=>/\.(?:tsx?|mjs|js|json)$/.test(p)&&!p.includes("/node_modules/")));
const tests=new Set([...inventory.frontend,...inventory.other,...inventory.sql].map(x=>x.path));
const refs=new Map();
const assertions=new Map();
const skipped=new Map();
function local(from,spec){
 if(!spec.startsWith(".")&&!spec.startsWith("@/"))return null;
 const p=spec.startsWith("@/")?"src/"+spec.slice(2):rel(path.resolve(root,path.dirname(from),spec));
 const candidates=[p,p+".ts",p+".tsx",p+".js",p+".mjs",p+".json",p+"/index.ts",p+"/index.tsx",p+"/index.js",p.replace(/\.js$/,".ts")];
 return candidates.find(x=>sources.has(x))??null;
}
for(const p of sources){
 if(!/\.(tsx?|mjs|js)$/.test(p))continue;
 const contents=fs.readFileSync(full(p),"utf8");
 const ast=ts.createSourceFile(p,contents,ts.ScriptTarget.Latest,true);
 const edges=new Set(),names=[],excluded=[];
 function add(node){if(node&&ts.isStringLiteralLike(node)){const next=local(p,node.text);if(next)edges.add(next);}}
 function visit(node){
  if(ts.isImportDeclaration(node)||ts.isExportDeclaration(node)){
   if(!node.isTypeOnly&&!node.importClause?.isTypeOnly)add(node.moduleSpecifier);
  }else if(ts.isCallExpression(node)){
   if(node.expression.kind===ts.SyntaxKind.ImportKeyword||node.expression.getText(ast)==="require")add(node.arguments[0]);
   const expr=node.expression.getText(ast);
   if(/^(?:it|test|describe)(?:\.(?:each|skip|todo|only|concurrent|fails|skipIf|runIf))*$/.test(expr)){
    if(/\.(?:skip|todo|only|fails|skipIf|runIf)\b/.test(expr))excluded.push(expr);
    if(node.arguments[0]&&ts.isStringLiteralLike(node.arguments[0]))names.push(node.arguments[0].text);
   }
  }
  ts.forEachChild(node,visit);
 }
 visit(ast);
 refs.set(p,[...edges]);assertions.set(p,names);skipped.set(p,excluded);
}
const roots=[...sources].filter(p=>/^src\/routes\/.*\.tsx?$/.test(p)||/^src\/(router|client|server|start)\.tsx?$/.test(p)||/^supabase\/functions\/[^/]+\/index\.ts$/.test(p));
const active=new Set(),queue=[...roots];
while(queue.length){const p=queue.pop();if(active.has(p)||tests.has(p))continue;active.add(p);for(const n of refs.get(p)??[])queue.push(n);}
console.log("AUDIT_RUNTIME_ROOTS "+JSON.stringify(roots));
for(const [kind,rows] of Object.entries({frontend:inventory.frontend,sql:inventory.sql,other:inventory.other})){
 for(const row of rows){
  const p=row.path;
  const imports=(refs.get(p)??[]).map(d=>({path:d,reachable:active.has(d)}));
  const names=assertions.get(p)??[];
  const sqlIncludes=kind==="sql"?[...fs.readFileSync(full(p),"utf8").matchAll(/^\\ir\s+([^\s]+)\s*$/gm)].map(x=>x[1]):[];
  console.log("AUDIT_SUITE "+JSON.stringify({kind,path:p,group:row.group,imports,names,excluded:skipped.get(p)??[],sqlIncludes}));
 }
}
console.log("AUDIT_TOTAL "+JSON.stringify({frontend:inventory.frontend.length,sql:inventory.sql.length,other:inventory.other.length,reachableModules:active.size,retired:inventory.retired?.length??0}));
