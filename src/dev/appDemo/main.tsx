import './installBackend'; // Must be first: swaps fetch and storage before app code loads.
import '@/polyfills';
import { createRoot } from 'react-dom/client';
import '@/index.css';
import { DemoApp } from './DemoApp';

createRoot(document.getElementById('root')!).render(<DemoApp />);
