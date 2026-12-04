import {handleDevelopment} from '@/lib/server/development-api';
export const runtime='nodejs';
export const dynamic='force-dynamic';
export function GET(request:Request){return handleDevelopment(request,'trades');}
export function OPTIONS(request:Request){return handleDevelopment(request,'trades');}
