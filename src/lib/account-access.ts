/** Manual profile deactivation and the temporary/permanent login ban are
 * separate persisted states. Display effective access, not profiles.active
 * alone, to avoid a checked box on a blocked employee. */
export function effectiveAccountActive(
 profileActive:boolean,
 security?:{is_locked:boolean},
):boolean {
 return profileActive && security?.is_locked===false;
}
