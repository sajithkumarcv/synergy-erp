import React, { useState, useEffect } from 'react';
import { variables, authHeaders } from '../Variable';
import { fmtDate } from './jobConstants';

// ─────────────────────────────────────────────────────────────
// JobStatusStrip — Job → Budget → BOM approval state at the top
// of the job page. Read only, no amounts. Each box opens the
// place where that approval is done.
// ─────────────────────────────────────────────────────────────

const getJson = (path) =>
    fetch(`${variables.API_URL}${path}`, { headers: authHeaders() })
        .then(r => { if (!r.ok) throw new Error(`HTTP ${r.status}`); return r.json(); });

// tone: ok = approved, wait = draft / pending, bad = rejected, none = nothing yet
const LOADING = { tone: 'none', text: '…' };
const FAILED  = { tone: 'none', text: 'Not available' };

const jobState = (approvalStatus) => {
    switch (approvalStatus || 'Draft') {
        case 'Approved': return { tone: 'ok',   text: 'Approved' };
        case 'Rejected': return { tone: 'bad',  text: 'Rejected' };
        case 'Draft':    return { tone: 'wait', text: 'Draft' };
        default:         return { tone: 'wait', text: 'Pending Approval' };
    }
};

const approvedNote = (by, date) =>
    [by && `by ${by}`, date && fmtDate(date)].filter(Boolean).join(' · ');

const loadBudgetState = async (jobId) => {
    const id        = encodeURIComponent(jobId);
    const revisions = await getJson(`jobbudget/${id}/revisions`);
    const current   = revisions.find(r => r.isCurrent);

    if (!current) {
        // Item lines can exist before any header amount does.
        const items = await getJson(`jobbudget/${id}/items`);
        return items.length ? { tone: 'wait', text: 'Draft' } : { tone: 'none', text: 'Not started' };
    }
    const rev = revisions.length > 1 ? ` · Rev ${current.rvNo}` : '';
    if (current.isApproved) {
        return { tone: 'ok', text: `Approved${rev}`, note: approvedNote(current.approvedBy, current.approvedDate) };
    }
    const lastApproved = revisions.find(r => r.isApproved);   // list is newest first
    return {
        tone: 'wait',
        text: `Draft${rev}`,
        note: lastApproved ? `Rev ${lastApproved.rvNo} was approved` : 'Not approved',
    };
};

const loadBomState = async (jobId) => {
    const res  = await getJson(`bom/search?jobId=${encodeURIComponent(jobId)}&page=1&pageSize=50`);
    const boms = res.data || [];
    if (boms.length === 0) return { tone: 'none', text: 'Not started' };

    if (boms.length > 1) {
        const approved = boms.filter(b => b.bomStatus === 'Approved').length;
        return {
            tone: approved === boms.length ? 'ok' : 'wait',
            text: `${approved} of ${boms.length} approved`,
        };
    }
    const bom     = boms[0];
    const version = bom.bomVersion > 1 ? ` · V${bom.bomVersion}` : '';
    const state   =
        bom.bomStatus === 'Approved' ? { tone: 'ok',   text: `Approved${version}`, note: approvedNote(bom.bomApprovedBy, bom.bomApprovedDate) }
      : bom.bomStatus === 'Rejected' ? { tone: 'bad',  text: `Rejected${version}` }
      : bom.bomStatus === 'Draft'    ? { tone: 'wait', text: `Draft${version}`, note: 'Not approved' }
      :                                { tone: 'wait', text: `${bom.bomStatus}${version}` };
    return { ...state, bomHeaderId: bom.bomHeaderId };
};

const Box = ({ label, state, onClick, hint }) => (
    <button type="button"
        className={`jd-appr-box jd-appr-${state.tone}`}
        onClick={onClick || undefined}
        disabled={!onClick}
        title={onClick ? hint : undefined}>
        <span className="jd-appr-label">{label}</span>
        <span className="jd-appr-text">{state.text}</span>
        {state.note && <span className="jd-appr-note">{state.note}</span>}
    </button>
);

// refreshKey: change it to re-read budget and BOM (the job page passes the open tab)
const JobStatusStrip = ({ jobId, approvalStatus, refreshKey, onOpenJobApproval, onOpenBudget, onOpenBom }) => {
    const [budget, setBudget] = useState(LOADING);
    const [bom,    setBom]    = useState(LOADING);

    useEffect(() => { setBudget(LOADING); setBom(LOADING); }, [jobId]);

    useEffect(() => {
        let live = true;   // a slower earlier answer must not overwrite a newer one
        loadBudgetState(jobId)
            .then(s => { if (live) setBudget(s); })
            .catch(() => { if (live) setBudget(FAILED); });
        loadBomState(jobId)
            .then(s => { if (live) setBom(s); })
            .catch(() => { if (live) setBom(FAILED); });
        return () => { live = false; };
    }, [jobId, refreshKey]);

    return (
        <div className="jd-appr-strip">
            <Box label="Job"    state={jobState(approvalStatus)} onClick={onOpenJobApproval} hint="Open job approval" />
            <span className="jd-appr-arrow">→</span>
            <Box label="Budget" state={budget} onClick={onOpenBudget} hint="Open the budget" />
            <span className="jd-appr-arrow">→</span>
            <Box label="BOM"    state={bom}
                onClick={onOpenBom && bom.tone !== 'none' ? () => onOpenBom(bom.bomHeaderId) : null}
                hint="Open the BOM" />
        </div>
    );
};

export default JobStatusStrip;
