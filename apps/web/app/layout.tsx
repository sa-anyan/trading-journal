import type {Metadata} from 'next';
import './globals.css';
export const metadata:Metadata={title:'T-Journal · Development Trades',description:'Private T-Journal development preview. Review trades saved through the development ChatGPT connector.',robots:{index:false,follow:false}};
export default function RootLayout({children}:{children:React.ReactNode}){return <html lang="en"><body>{children}</body></html>;}
