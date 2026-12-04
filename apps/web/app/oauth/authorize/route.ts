import {handleDevelopment} from '@/lib/server/development-api';
export const runtime='nodejs';
export const dynamic='force-dynamic';
export function GET(request:Request){return handleDevelopment(request,'authorize');}
export function POST(request:Request){return handleDevelopment(request,'authorize');}
