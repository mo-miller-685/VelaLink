import { AGREEMENT_VERSION } from '../model/AppAgreement';
import { BODY_SIZE, INK, LINE, MUTED, SUPPORT_SIZE, SURFACE_2 } from '../ui/Theme';
import { SectionHeading } from './PagePatterns';

@Builder
function agreementClause(title: Resource, body: Resource) {
  Column({ space: 2 }) {
    SectionHeading({ title: title })
    Text(body).fontSize(BODY_SIZE).fontColor(INK).width('100%')
  }
  .width('100%').alignItems(HorizontalAlign.Start)
}

@Builder
export function agreementContent() {
  Column({ space: 14 }) {
    Text($r('app.string.agreement_version', AGREEMENT_VERSION)).fontSize(SUPPORT_SIZE).fontColor(MUTED)
      .width('100%')
    Column() {
      agreementClause($r('app.string.agreement_notice'), $r('app.string.agreement_notice_body'))
    }
    .width('100%').padding(14).borderRadius(14).backgroundColor(SURFACE_2).border({ width: 1, color: LINE })
    agreementClause($r('app.string.agreement_scope'), $r('app.string.agreement_scope_body'))
    agreementClause($r('app.string.agreement_regions'), $r('app.string.agreement_regions_body'))
    agreementClause($r('app.string.agreement_use'), $r('app.string.agreement_use_body'))
    agreementClause($r('app.string.agreement_responsibility'), $r('app.string.agreement_responsibility_body'))
    agreementClause($r('app.string.agreement_disclaimer'), $r('app.string.agreement_disclaimer_body'))
    agreementClause($r('app.string.agreement_third_party'), $r('app.string.agreement_third_party_body'))
    agreementClause($r('app.string.agreement_network'), $r('app.string.agreement_network_body'))
    agreementClause($r('app.string.agreement_data'), $r('app.string.agreement_data_body'))
    agreementClause($r('app.string.agreement_distribution'), $r('app.string.agreement_distribution_body'))
    agreementClause($r('app.string.agreement_record'), $r('app.string.agreement_record_body'))
  }
  .width('100%').alignItems(HorizontalAlign.Start)
}
