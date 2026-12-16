import React, { useEffect, useState } from 'react';
import { variables, authHeaders } from '../../Variable';
import { fmt } from '../procurementConstants';

// Remaining budget for a PO: the chosen budget header and the whole job.
// Figures come from purchaseorder/budget-check (sp_GetPOBudgetCheck): base currency,
// before tax, latest approved budget revision, committed = submitted / approved POs
// (Draft, Cancelled, Rejected do not count; the PO on screen counts its own lines).
// Approval checks the whole-job figure.
const BudgetStrip = ({ jobId, categoryId, poId = 0, refreshKey = 0, style }) => {
    const [header, setHeader] = useState(null);
    const [job,    setJob]    = useState(null);
    const [failed, setFailed] = useState(false);

    useEffect(() => {
        if (!jobId || !categoryId) { setHeader(null); setJob(null); setFailed(false); return; }
        let live = true;
        const base = `${variables.API_URL}purchaseorder/budget-check?jobId=${encodeURIComponent(jobId)}&poId=${poId || 0}`;
        const get = url => fetch(url, { headers: authHeaders() }).then(r => { if (!r.ok) throw new Error(); return r.json(); });
        Promise.all([get(`${base}&categoryId=${categoryId}`), get(base)])
            .then(([h, j]) => { if (live) { setHeader(h); setJob(j); setFailed(false); } })
            .catch(() => { if (live) { setHeader(null); setJob(null); setFailed(true); } });
        return () => { live = false; };
    }, [jobId, categoryId, poId, refreshKey]);

    if (!jobId || !categoryId) return null;
    if (failed) return <div style={{ ...box, ...style, color: '#64748b' }}>Budget figures could not be loaded.</div>;
    if (!header || !job) return <div style={{ ...box, ...style, color: '#64748b' }}>Loading budget…</div>;

    const row = (label, d, strong) => {
        const none = !(Number(d.budgeted) > 0);
        const rem  = Number(d.remaining) || 0;
        return (
            <div style={{ display: 'flex', gap: 14, flexWrap: 'wrap', alignItems: 'baseline' }}>
                <span style={{ minWidth: 190, fontWeight: strong ? 700 : 600 }}>{label}</span>
                {none
                    ? <span style={{ color: '#b45309' }}>No approved budget</span>
                    : <>
                        <span>Budget <strong>{fmt(d.budgeted)}</strong></span>
                        <span>Committed <strong>{fmt(d.committed)}</strong></span>
                        <span>Remaining <strong style={{ color: rem >= 0 ? '#166534' : '#dc2626' }}>{fmt(rem)}</strong></span>
                      </>}
            </div>
        );
    };

    return (
        <div style={{ ...box, ...style }}>
            {row(`Budget header${header.categoryName ? ' "' + header.categoryName + '"' : ''}`, header)}
            {row('Whole job (checked at approval)', job, true)}
            <div style={{ fontSize: 10.5, color: '#64748b', marginTop: 2 }}>
                Base currency, before tax. Committed = submitted and approved POs; drafts do not count.
            </div>
        </div>
    );
};

// Job Overview: how much can still be ordered on POs, per budget header and for the
// whole job. Same figures as the PO screens and approval (POs only; the Overview's
// "Actual" also counts issues, manhours and expenses).
export const JobPoBudgetStrip = ({ jobId, categories = [], currency = '', refreshKey = '', style }) => {
    const [rows,   setRows]   = useState(null);
    const [job,    setJob]    = useState(null);
    const [failed, setFailed] = useState(false);
    const catKey = categories.map(c => c.id).join(',');

    useEffect(() => {
        if (!jobId) { setRows(null); setJob(null); return; }
        let live = true;
        const base = `${variables.API_URL}purchaseorder/budget-check?jobId=${encodeURIComponent(jobId)}`;
        const get = url => fetch(url, { headers: authHeaders() }).then(r => { if (!r.ok) throw new Error(); return r.json(); });
        Promise.all([get(base), ...categories.map(c => get(`${base}&categoryId=${c.id}`).then(d => ({ ...d, label: c.name })))])
            .then(([j, ...h]) => { if (live) { setJob(j); setRows(h); setFailed(false); } })
            .catch(() => { if (live) { setJob(null); setRows(null); setFailed(true); } });
        return () => { live = false; };
        // eslint-disable-next-line react-hooks/exhaustive-deps
    }, [jobId, catKey, refreshKey]);

    if (!jobId) return null;
    if (failed) return <div style={{ ...box, ...style, color: '#64748b' }}>PO budget figures could not be loaded.</div>;
    if (!rows || !job) return <div style={{ ...box, ...style, color: '#64748b' }}>Loading PO budget…</div>;

    const td = { padding: '3px 10px', textAlign: 'right', fontFamily: 'Courier New', whiteSpace: 'nowrap' };
    const line = (label, d, strong, key) => {
        const none = !(Number(d.budgeted) > 0);
        const rem  = Number(d.remaining) || 0;
        return (
            <tr key={key} style={strong ? { borderTop: '1px solid #bae6fd', fontWeight: 700 } : undefined}>
                <td style={{ padding: '3px 10px 3px 0' }}>{label}</td>
                {none
                    ? <td colSpan={3} style={{ ...td, color: '#b45309', fontFamily: 'inherit' }}>No approved budget</td>
                    : <>
                        <td style={td}>{fmt(d.budgeted)}</td>
                        <td style={td}>{fmt(d.committed)}</td>
                        <td style={{ ...td, fontWeight: 700, color: rem >= 0 ? '#166534' : '#dc2626' }}>{fmt(rem)}</td>
                      </>}
            </tr>
        );
    };

    return (
        <div style={{ ...box, ...style }}>
            <div style={{ fontWeight: 700, color: '#0369a1' }}>Left to order on POs{currency ? ` (${currency})` : ''}</div>
            <div style={{ overflowX: 'auto' }}>
                <table style={{ borderCollapse: 'collapse', fontSize: 12 }}>
                    <thead>
                        <tr style={{ color: '#64748b', fontSize: 10.5, textTransform: 'uppercase', letterSpacing: '.3px' }}>
                            <th style={{ textAlign: 'left', padding: '2px 10px 2px 0' }}>Budget header</th>
                            <th style={{ ...td, fontFamily: 'inherit' }}>Budget</th>
                            <th style={{ ...td, fontFamily: 'inherit' }}>Committed POs</th>
                            <th style={{ ...td, fontFamily: 'inherit' }}>Remaining</th>
                        </tr>
                    </thead>
                    <tbody>
                        {rows.map((r, i) => line(r.label, r, false, i))}
                        {line('Whole job (checked at approval)', job, true, 'job')}
                    </tbody>
                </table>
            </div>
            <div style={{ fontSize: 10.5, color: '#64748b' }}>
                Base currency, before tax, latest approved budget. Committed = submitted and approved POs; drafts do not count. "Actual" below also counts issues, manhours and expenses.
            </div>
        </div>
    );
};

const box = {
    background: '#f0f9ff', border: '1px solid #bae6fd', borderRadius: 6,
    padding: '8px 12px', fontSize: 12, color: '#0f172a', display: 'flex', flexDirection: 'column', gap: 4,
};

export default BudgetStrip;
