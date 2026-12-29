// G15 VP9 fase 4d: tabelas de probabilidade padrao do VP9 (2048 bytes por contexto, formato do HCP Gen9+).
// Portado de intel-media-driver 20.1.1 (codechal_decode_vp9.cpp: ContextBufferInit/CtxBufDiffInit), MIT, sem mudanca
// de logica; tabelas em third_party/codec_def_vp9_probs.h (libvpx, BSD, via intel-media-driver). Licenca original abaixo.
/*
* Copyright (c) 2012-2018, Intel Corporation
*
* Permission is hereby granted, free of charge, to any person obtaining a
* copy of this software and associated documentation files (the "Software"),
* to deal in the Software without restriction, including without limitation
* the rights to use, copy, modify, merge, publish, distribute, sublicense,
* and/or sell copies of the Software, and to permit persons to whom the
* Software is furnished to do so, subject to the following conditions:
*
* The above copyright notice and this permission notice shall be included
* in all copies or substantial portions of the Software.
*
* THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS
* OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
* FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL
* THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR
* OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE,
* ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR
* OTHER DEALINGS IN THE SOFTWARE.
*/
#include <stdint.h>
#include <string.h>
#include "codec_def_vp9_probs.h"
#define CODECHAL_VP9_PARTITION_CONTEXTS       (4 * 4)
#define CODECHAL_VP9_CLASS0_SIZE              (1 << 1)
#define CODECHAL_VP9_MV_OFFSET_BITS           (11 + 1 - 2)
#define CODEC_VP9_PARTITION_TYPES             4
#define CODEC_VP9_TX_SIZES                    4
#define CODEC_VP9_SUPER_BLOCK_WIDTH          64
#define CODEC_VP9_SUPER_BLOCK_HEIGHT         64
#define CODEC_VP9_MIN_BLOCK_WIDTH            8
#define CODEC_VP9_MIN_BLOCK_HEIGHT           8
#define CODEC_VP9_BLOCK_TYPES                 2 //Outside dimension.  0 = Y with DC, 1 = UV
#define CODEC_VP9_REF_TYPES                   2 // intra=0, inter=1
#define CODEC_VP9_COEF_BANDS                  6 //Middle dimension reflects the coefficient position within the transform.
#define CODEC_VP9_UNCONSTRAINED_NODES         3
#define CODEC_VP9_PREV_COEF_CONTEXTS          6
#define CODEC_VP9_MBSKIP_CONTEXTS             3
#define CODEC_VP9_INTER_MODE_CONTEXTS         7
#define CODEC_VP9_INTER_MODES                 4 //NEAREST_MV, NEAR_MV, ZERO_MV, NEW_MV
#define CODEC_VP9_SWITCHABLE_FILTERS          3   // number of switchable filters
#define CODEC_VP9_INTRA_INTER_CONTEXTS        4
#define CODEC_VP9_COMP_INTER_CONTEXTS         5
#define CODEC_VP9_REF_CONTEXTS                5
#define CODEC_VP9_BLOCK_SIZE_GROUPS           4
#define CODEC_VP9_INTRA_MODES                 10 //DC_PRED,V_PRED,H_PRED,D45_PRED,D135_PRED,D117_PRED,D153_PRED,D207_PRED,D63_PRED,TM_PRED
#define CODEC_VP9_PARTITION_PLOFFSET          4  // number of probability models per block size
#define CODEC_VP9_MV_JOINTS                   4
#define CODEC_VP9_MV_CLASSES                  11
#define CODEC_VP9_CLASS0_BITS                 1  /* bits at integer precision for class 0 */
#define CODEC_VP9_MV_FP_SIZE                  4
#define CODEC_VP9_NUM_REF_FRAMES_LOG2         3
#define CODEC_VP9_NUM_REF_FRAMES              (1 << CODEC_VP9_NUM_REF_FRAMES_LOG2)
#define CODEC_VP9_NUM_CONTEXTS                4
#define CODEC_VP9_MAX_REF_LF_DELTAS           4
#define CODEC_VP9_MAX_MODE_LF_DELTAS          2
#define CODEC_VP9_PREDICTION_PROBS            3
#define CODEC_VP9_MAX_LOOP_FILTER             63
#define CODEC_VP9_MAX_QP                      255

int vp9CtxBufDiffInit(uint8_t *ctxBuffer, int setToKey);
int vp9CtxBufDiffInit(
    uint8_t             *ctxBuffer,
    int                  setToKey)
{
    int32_t i, j;
    uint32_t byteCnt = CODEC_VP9_INTER_PROB_OFFSET;
    //inter mode probs. have to be zeros for Key frame
    for (i = 0; i < CODEC_VP9_INTER_MODE_CONTEXTS; i++)
    {
        for (j = 0; j < CODEC_VP9_INTER_MODES - 1; j++)
        {
            if (!setToKey)
            {
                ctxBuffer[byteCnt++] = DefaultInterModeProbs[i][j];
            }
            else
            {
                //zeros for key frame
                byteCnt++;
            }
        }
    }
    //switchable interprediction probs
    for (i = 0; i < CODEC_VP9_SWITCHABLE_FILTERS + 1; i++)
    {
        for (j = 0; j < CODEC_VP9_SWITCHABLE_FILTERS - 1; j++)
        {
            if (!setToKey)
            {
                ctxBuffer[byteCnt++] = DefaultSwitchableInterpProb[i][j];
            }
            else
            {
                //zeros for key frame
                byteCnt++;
            }
        }
    }
    //intra inter probs
    for (i = 0; i < CODEC_VP9_INTRA_INTER_CONTEXTS; i++)
    {
        if (!setToKey)
        {
            ctxBuffer[byteCnt++] = DefaultIntraInterProb[i];
        }
        else
        {
            //zeros for key frame
            byteCnt++;
        }
    }
    //comp inter probs
    for (i = 0; i < CODEC_VP9_COMP_INTER_CONTEXTS; i++)
    {
        if (!setToKey)
        {
            ctxBuffer[byteCnt++] = DefaultCompInterProb[i];
        }
        else
        {
            //zeros for key frame
            byteCnt++;
        }
    }
    //single ref probs
    for (i = 0; i < CODEC_VP9_REF_CONTEXTS; i++)
    {
        for (j = 0; j < 2; j++)
        {
            if (!setToKey)
            {
                ctxBuffer[byteCnt++] = DefaultSingleRefProb[i][j];
            }
            else
            {
                //zeros for key frame
                byteCnt++;
            }
        }
    }
    //comp ref probs
    for (i = 0; i < CODEC_VP9_REF_CONTEXTS; i++)
    {
        if (!setToKey)
        {
            ctxBuffer[byteCnt++] = DefaultCompRefProb[i];
        }
        else
        {
            //zeros for key frame
            byteCnt++;
        }
    }
    //y mode probs
    for (i = 0; i < CODEC_VP9_BLOCK_SIZE_GROUPS; i++)
    {
        for (j = 0; j < CODEC_VP9_INTRA_MODES - 1; j++)
        {
            if (!setToKey)
            {
                ctxBuffer[byteCnt++] = DefaultIFYProb[i][j];
            }
            else
            {
                //zeros for key frame, since HW will not use this buffer, but default right buffer.
                byteCnt++;
            }
        }
    }
    //partition probs, key & intra-only frames use key type, other inter frames use inter type
    for (i = 0; i < CODECHAL_VP9_PARTITION_CONTEXTS; i++)
    {
        for (j = 0; j < CODEC_VP9_PARTITION_TYPES - 1; j++)
        {
            if (setToKey)
            {
                ctxBuffer[byteCnt++] = DefaultKFPartitionProb[i][j];
            }
            else
            {
                ctxBuffer[byteCnt++] = DefaultPartitionProb[i][j];
            }
        }
    }
    //nmvc joints
    for (i = 0; i < (CODEC_VP9_MV_JOINTS - 1); i++)
    {
        if (!setToKey)
        {
            ctxBuffer[byteCnt++] = DefaultNmvContext.joints[i];
        }
        else
        {
            //zeros for key frame
            byteCnt++;
        }
    }
    //nmvc comps
    for (i = 0; i < 2; i++)
    {
        if (!setToKey)
        {
            ctxBuffer[byteCnt++] = DefaultNmvContext.comps[i].sign;
            for (j = 0; j < (CODEC_VP9_MV_CLASSES - 1); j++)
            {
                ctxBuffer[byteCnt++] = DefaultNmvContext.comps[i].classes[j];
            }
            for (j = 0; j < (CODECHAL_VP9_CLASS0_SIZE - 1); j++)
            {
                ctxBuffer[byteCnt++] = DefaultNmvContext.comps[i].class0[j];
            }
            for (j = 0; j < CODECHAL_VP9_MV_OFFSET_BITS; j++)
            {
                ctxBuffer[byteCnt++] = DefaultNmvContext.comps[i].bits[j];
            }
        }
        else
        {
            byteCnt += 1;
            byteCnt += (CODEC_VP9_MV_CLASSES - 1);
            byteCnt += (CODECHAL_VP9_CLASS0_SIZE - 1);
            byteCnt += (CODECHAL_VP9_MV_OFFSET_BITS);
        }
    }
    for (i = 0; i < 2; i++)
    {
        if (!setToKey)
        {
            for (j = 0; j < CODECHAL_VP9_CLASS0_SIZE; j++)
            {
                for (int32_t k = 0; k < (CODEC_VP9_MV_FP_SIZE - 1); k++)
                {
                    ctxBuffer[byteCnt++] = DefaultNmvContext.comps[i].class0_fp[j][k];
                }
            }
            for (j = 0; j < (CODEC_VP9_MV_FP_SIZE - 1); j++)
            {
                ctxBuffer[byteCnt++] = DefaultNmvContext.comps[i].fp[j];
            }
        }
        else
        {
            byteCnt += (CODECHAL_VP9_CLASS0_SIZE * (CODEC_VP9_MV_FP_SIZE - 1));
            byteCnt += (CODEC_VP9_MV_FP_SIZE - 1);
        }
    }
    for (i = 0; i < 2; i++)
    {
        if (!setToKey)
        {
            ctxBuffer[byteCnt++] = DefaultNmvContext.comps[i].class0_hp;
            ctxBuffer[byteCnt++] = DefaultNmvContext.comps[i].hp;
        }
        else
        {
            byteCnt += 2;
        }
    }

    //47 bytes of zeros
    byteCnt += 47;

    //uv mode probs
    for (i = 0; i < CODEC_VP9_INTRA_MODES; i++)
    {
        for (j = 0; j < CODEC_VP9_INTRA_MODES - 1; j++)
        {
            if (setToKey)
            {
                ctxBuffer[byteCnt++] = DefaultKFUVModeProb[i][j];
            }
            else
            {
                ctxBuffer[byteCnt++] = DefaultIFUVProbs[i][j];
            }
        }
    }

    return 0;
}

int vp9ContextBufferInit(
    uint8_t             *ctxBuffer,
    int                  setToKey)
{

    memset(ctxBuffer, 0, CODEC_VP9_SEG_PROB_OFFSET);

    int32_t i, j;
    uint32_t byteCnt = 0;
    //TX probs
    for (i = 0; i < CODEC_VP9_TX_SIZE_CONTEXTS; i++)
    {
        for (j = 0; j < CODEC_VP9_TX_SIZES - 3; j++)
        {
            ctxBuffer[byteCnt++] = DefaultTxProbs.p8x8[i][j];
        }
    }
    for (i = 0; i < CODEC_VP9_TX_SIZE_CONTEXTS; i++)
    {
        for (j = 0; j < CODEC_VP9_TX_SIZES - 2; j++)
        {
            ctxBuffer[byteCnt++] = DefaultTxProbs.p16x16[i][j];
        }
    }
    for (i = 0; i < CODEC_VP9_TX_SIZE_CONTEXTS; i++)
    {
        for (j = 0; j < CODEC_VP9_TX_SIZES - 1; j++)
        {
            ctxBuffer[byteCnt++] = DefaultTxProbs.p32x32[i][j];
        }
    }

    //52 bytes of zeros
    byteCnt += 52;

    uint8_t blocktype = 0;
    uint8_t reftype = 0;
    uint8_t coeffbands = 0;
    uint8_t unConstrainedNodes = 0;
    uint8_t prevCoefCtx = 0;
    //coeff probs
    for (blocktype = 0; blocktype < CODEC_VP9_BLOCK_TYPES; blocktype++)
    {
        for (reftype = 0; reftype < CODEC_VP9_REF_TYPES; reftype++)
        {
            for (coeffbands = 0; coeffbands < CODEC_VP9_COEF_BANDS; coeffbands++)
            {
                uint8_t numPrevCoeffCtxts = (coeffbands == 0) ? 3 : CODEC_VP9_PREV_COEF_CONTEXTS;
                for (prevCoefCtx = 0; prevCoefCtx < numPrevCoeffCtxts; prevCoefCtx++)
                {
                    for (unConstrainedNodes = 0; unConstrainedNodes < CODEC_VP9_UNCONSTRAINED_NODES; unConstrainedNodes++)
                    {
                        ctxBuffer[byteCnt++] = DefaultCoefProbs4x4[blocktype][reftype][coeffbands][prevCoefCtx][unConstrainedNodes];
                    }
                }
            }
        }
    }

    for (blocktype = 0; blocktype < CODEC_VP9_BLOCK_TYPES; blocktype++)
    {
        for (reftype = 0; reftype < CODEC_VP9_REF_TYPES; reftype++)
        {
            for (coeffbands = 0; coeffbands < CODEC_VP9_COEF_BANDS; coeffbands++)
            {
                uint8_t numPrevCoeffCtxts = (coeffbands == 0) ? 3 : CODEC_VP9_PREV_COEF_CONTEXTS;
                for (prevCoefCtx = 0; prevCoefCtx < numPrevCoeffCtxts; prevCoefCtx++)
                {
                    for (unConstrainedNodes = 0; unConstrainedNodes < CODEC_VP9_UNCONSTRAINED_NODES; unConstrainedNodes++)
                    {
                        ctxBuffer[byteCnt++] = DefaultCoefPprobs8x8[blocktype][reftype][coeffbands][prevCoefCtx][unConstrainedNodes];
                    }
                }
            }
        }
    }

    for (blocktype = 0; blocktype < CODEC_VP9_BLOCK_TYPES; blocktype++)
    {
        for (reftype = 0; reftype < CODEC_VP9_REF_TYPES; reftype++)
        {
            for (coeffbands = 0; coeffbands < CODEC_VP9_COEF_BANDS; coeffbands++)
            {
                uint8_t numPrevCoeffCtxts = (coeffbands == 0) ? 3 : CODEC_VP9_PREV_COEF_CONTEXTS;
                for (prevCoefCtx = 0; prevCoefCtx < numPrevCoeffCtxts; prevCoefCtx++)
                {
                    for (unConstrainedNodes = 0; unConstrainedNodes < CODEC_VP9_UNCONSTRAINED_NODES; unConstrainedNodes++)
                    {
                        ctxBuffer[byteCnt++] = DefaultCoefProbs16x16[blocktype][reftype][coeffbands][prevCoefCtx][unConstrainedNodes];
                    }
                }
            }
        }
    }

    for (blocktype = 0; blocktype < CODEC_VP9_BLOCK_TYPES; blocktype++)
    {
        for (reftype = 0; reftype < CODEC_VP9_REF_TYPES; reftype++)
        {
            for (coeffbands = 0; coeffbands < CODEC_VP9_COEF_BANDS; coeffbands++)
            {
                uint8_t numPrevCoeffCtxts = (coeffbands == 0) ? 3 : CODEC_VP9_PREV_COEF_CONTEXTS;
                for (prevCoefCtx = 0; prevCoefCtx < numPrevCoeffCtxts; prevCoefCtx++)
                {
                    for (unConstrainedNodes = 0; unConstrainedNodes < CODEC_VP9_UNCONSTRAINED_NODES; unConstrainedNodes++)
                    {
                        ctxBuffer[byteCnt++] = DefaultCoefProbs32x32[blocktype][reftype][coeffbands][prevCoefCtx][unConstrainedNodes];
                    }
                }
            }
        }
    }

    //16 bytes of zeros
    byteCnt += 16;

    // mb skip probs
    for (i = 0; i < CODEC_VP9_MBSKIP_CONTEXTS; i++)
    {
        ctxBuffer[byteCnt++] = DefaultMbskipProbs[i];
    }

    // populate prob values which are different between Key and Non-Key frame
    vp9CtxBufDiffInit(ctxBuffer, setToKey);

    //skip Seg tree/pred probs, updating not done in this function.
    byteCnt = CODEC_VP9_SEG_PROB_OFFSET;
    byteCnt += 7;
    byteCnt += 3;

    //28 bytes of zeros
    for (i = 0; i < 28; i++)
    {
        ctxBuffer[byteCnt++] = 0;
    }

    //Just a check.
    if (byteCnt > CODEC_VP9_PROB_MAX_NUM_ELEM)
    {
        
        return -1;
    }
    else
    {
        return 0;
    }
}

// ---------------------------------------------------------------------------------------------------------------------
// G15: maquina de estados das tabelas de probabilidade por quadro, portada de CodechalDecodeVp9::
// DetermineInternalBufferUpdate + ProbBufferPartialUpdatewithDrv + ProbBufFullUpdatewithDrv (mesma logica, em C).
#include "vp9prob.h"

void vp9ProbQuadro(Vp9ProbEst *e, const Vp9ProbQuadroIn *q, uint8_t *const probs[4], int *ctxIdx, int *resetSegId) {
    int keyFrame = !q->frame_type, intraOnly = q->intra_only, cur = q->frame_context_idx & 3;
    int resetAll = keyFrame || q->error_res || (q->reset_frame_context == 3 && q->intra_only);
    int resetSpecified = (q->reset_frame_context == 2 && q->intra_only);
    int copySeg = 0, resetFull = 0, resetPartial = 0, restoreInter = 0, saveInterTmp = 0;
    *resetSegId = keyFrame || q->is_scaling || q->error_res || q->intra_only;
    int idx = cur;
    if (!q->frame_type || q->intra_only || q->error_res) idx = 0;
    if (q->seg_enabled && q->seg_update_map) {
        copySeg = 1;
        for (int i = 0; i < 4; ++i) e->pendingCopySeg[i] = 1;
        e->pendingCopySeg[idx] = 0;
        memcpy(e->segTree, q->seg_tree, 7); memcpy(e->segPred, q->seg_pred, 3);
    } else if (q->seg_enabled && e->pendingCopySeg[idx]) {
        copySeg = 1; e->pendingCopySeg[idx] = 0;
    }
    if (resetAll) {
        resetFull = 1;
        e->pendingResetPartial = (keyFrame || intraOnly);
        for (int i = 1; i < 4; ++i) e->pendingResetFull[i] = 1;
        e->saveInter = 0;
    } else if (resetSpecified) {
        if (cur == 0) { resetFull = 1; e->pendingResetPartial = 1; e->saveInter = 0; }
        else {
            e->pendingResetFull[cur] = 1;
            if (!e->pendingResetPartial) { if (!e->saveInter) { saveInterTmp = 1; e->saveInter = 1; } resetPartial = 1; }
        }
    } else if (intraOnly) {
        if (!e->pendingResetPartial) { if (!e->saveInter) { saveInterTmp = 1; e->saveInter = 1; } resetPartial = 1; }
    } else if (e->pendingResetFull[cur]) {
        resetFull = 1; e->pendingResetFull[cur] = 0;
    } else if (cur == 0 && e->pendingResetPartial) {
        resetPartial = 1; e->pendingResetPartial = 0;
    } else if (cur == 0 && e->saveInter) {
        restoreInter = 1; e->saveInter = 0;
    }
    int keyDefault = keyFrame || intraOnly;
    uint8_t *d = probs[idx];
    if (resetFull && copySeg) {                       // ProbBufFullUpdatewithDrv
        vp9ContextBufferInit(d, keyDefault);
        memcpy(d + 2010, e->segTree, 7); memcpy(d + 2017, e->segPred, 3);
    } else {                                           // ProbBufferPartialUpdatewithDrv
        if (copySeg) { memcpy(d + 2010, e->segTree, 7); memcpy(d + 2017, e->segPred, 3); }
        if (saveInterTmp) memcpy(e->interSaved, d + 1667, 2010 - 1667);
        if (resetFull || resetPartial) {
            if (resetFull) vp9ContextBufferInit(d, keyDefault);
            else vp9CtxBufDiffInit(d, keyDefault);
        }
        if (restoreInter) memcpy(d + 1667, e->interSaved, 2010 - 1667);
    }
    *ctxIdx = idx;
}
