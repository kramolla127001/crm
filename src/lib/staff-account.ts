/** Optional Telegram user ID: decimal digits, separate from @username. */
export function isValidTelegramId(value:string):boolean {
 const trimmed=value.trim();
 return trimmed==="" || /^[1-9][0-9]{0,19}$/.test(trimmed);
}
