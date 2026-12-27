// G15 VP9: tabelas de probabilidade (vp9prob.c)
#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
int vp9ContextBufferInit(uint8_t *ctxBuffer, int setToKey);
int vp9CtxBufDiffInit(uint8_t *ctxBuffer, int setToKey);

typedef struct {
    uint8_t pendingCopySeg[4], pendingResetFull[4], pendingResetPartial, saveInter;
    uint8_t segTree[7], segPred[3];
    uint8_t interSaved[2010 - 1667];
} Vp9ProbEst;

typedef struct {
    uint8_t frame_type, intra_only, error_res, reset_frame_context, frame_context_idx, is_scaling;
    uint8_t seg_enabled, seg_update_map, seg_tree[7], seg_pred[3];
} Vp9ProbQuadroIn;

// Prepara (pelo processador) a tabela do contexto usado pelo quadro; *ctxIdx = tabela a usar; *resetSegId = zerar o mapa
// de segmentos antes do quadro.
void vp9ProbQuadro(Vp9ProbEst *e, const Vp9ProbQuadroIn *q, uint8_t *const probs[4], int *ctxIdx, int *resetSegId);
#ifdef __cplusplus
}
#endif
