/** Table paging acts on the already access-restricted, filtered and sorted list. */
export const TASK_TABLE_PAGE_SIZE=20;

export type PaginationItem=number|"ellipsis";

export function getTaskTablePageCount(totalItems:number,pageSize=TASK_TABLE_PAGE_SIZE):number{
 return Math.max(1,Math.ceil(Math.max(0,totalItems)/Math.max(1,pageSize)));
}
export function clampTaskTablePage(page:number,pageCount:number):number{
 return Number.isFinite(page) ? Math.min(Math.max(1,Math.floor(page)),Math.max(1,pageCount)) : 1;
}
export function taskTablePageItems(current:number,totalPages:number):PaginationItem[]{
 const last=Math.max(1,totalPages);
 if(last<=7)return Array.from({length:last},(_,i)=>i+1);
 const page=clampTaskTablePage(current,last);
 const shown=new Set<number>([1,last]);
 if(page<=3){shown.add(2);shown.add(3);}
 if(page>=last-2){shown.add(last-1);shown.add(last-2);}
 for(let n=Math.max(2,page-1);n<=Math.min(last-1,page+1);n++)shown.add(n);
 const ordered=[...shown].sort((a,b)=>a-b);
 const result:PaginationItem[]=[];
 let previous=0;
 for(const n of ordered){
  if(previous>0&&n-previous===2)result.push(previous+1);
  else if(previous>0&&n-previous>2)result.push("ellipsis");
  result.push(n);
  previous=n;
 }
 return result;
}
