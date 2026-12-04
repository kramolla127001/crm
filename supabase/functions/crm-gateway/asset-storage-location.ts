/** Map a version's task-scoped authorization path to the actual private
 * Storage location. Only the server-side database may supply librarySourcePath.
 * Computer uploads remain in task-assets, shared library imports never copy.
 */
export type AssetStorageLocation={
 bucket:"task-assets"|"stylist-library";
 path:string;
};

export function assetStorageLocation(
 authorizationPath:string,librarySourcePath:unknown,
):AssetStorageLocation{
 if(typeof librarySourcePath==="string"&&librarySourcePath.length>0)
  return {bucket:"stylist-library",path:librarySourcePath};
 return {bucket:"task-assets",path:authorizationPath};
}
