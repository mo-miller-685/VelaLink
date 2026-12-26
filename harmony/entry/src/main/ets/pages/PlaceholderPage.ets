import { BACKGROUND, PAGE_PADDING, PAGE_TOP_PADDING, SECONDARY } from '../ui/Theme';

@Component
export struct PlaceholderPage {
  @Consume('appPageContentWidth') private pageContentWidth: number;
  @Prop title: ResourceStr = '';
  @Prop subtitle: string = '该页面将在后续批次迁移';

  build() {
    Column({ space: 12 }) {
      Text(this.title).fontSize(24).fontWeight(FontWeight.Bold)
      Text(this.subtitle).fontSize(14).fontColor(SECONDARY).textAlign(TextAlign.Center)
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Start)
    .padding({ left: PAGE_PADDING, right: PAGE_PADDING, top: PAGE_TOP_PADDING })
    .constraintSize({ maxWidth: this.pageContentWidth })
    .backgroundColor(BACKGROUND)
  }
}
